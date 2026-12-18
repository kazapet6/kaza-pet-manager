-- Remarcar atendimento COM mudanca de servicos e/ou sem Taxidog (so HML ate o dono liberar).
-- Nao altera nenhuma funcao existente. A remarcacao normal continua usando remarcar_atendimento_transacional.
-- Regras: pagamentos ja recebidos NUNCA sao apagados/alterados; se recebido > novo valor, grava o saldo para o dono resolver (sem estorno automatico).

create table if not exists public.atendimento_remarcacao_mudancas_060 (
  chave_idempotencia uuid primary key,
  atendimento_id uuid not null references public.atendimentos(id),
  mudou_transporte boolean not null,
  mudou_servicos boolean not null,
  antes jsonb not null,
  depois jsonb not null,
  valor_antes numeric(12,2) not null,
  valor_depois numeric(12,2) not null,
  total_recebido numeric(12,2) not null,
  saldo_a_devolver numeric(12,2) not null default 0 check (saldo_a_devolver >= 0),
  situacao text not null default 'pendente' check (situacao in ('pendente','resolvido')),
  registrado_por uuid,
  criado_em timestamptz not null default now()
);
create index if not exists atendimento_remarcacao_mudancas_060_atend_idx on public.atendimento_remarcacao_mudancas_060 (atendimento_id);
alter table public.atendimento_remarcacao_mudancas_060 enable row level security;
revoke all on public.atendimento_remarcacao_mudancas_060 from public, anon, authenticated;
grant select on public.atendimento_remarcacao_mudancas_060 to service_role;

create or replace function public.remarcar_com_mudancas_060(p_plano jsonb, p_mudanca jsonb, p_servicos_esperados uuid[], p_operador uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog'
as $f$
declare
  v_atend uuid := (p_plano->>'atendimentoId')::uuid;
  v_chave uuid := (p_plano->>'chaveIdempotencia')::uuid;
  v_plano jsonb := p_plano;
  v_atual public.atendimentos%rowtype;
  v_grupo public.grupos_agendamento%rowtype;
  v_anterior public.atendimento_remarcacoes%rowtype;
  v_mud public.atendimento_remarcacao_mudancas_060%rowtype;
  v_contratos uuid[];
  v_ativos uuid[];
  v_qtd integer;
  v_novo_grupo uuid;
  v_tira_taxi boolean := coalesce((p_mudanca->>'removerTaxidog')::boolean, false);
  v_novos jsonb := coalesce(p_mudanca->'servicosNovos', '[]'::jsonb);
  v_remover uuid[] := coalesce(array(select jsonb_array_elements_text(coalesce(p_mudanca->'servicosRemover','[]'::jsonb))::uuid), '{}');
  v_total_esperado numeric := nullif(p_mudanca->>'totalEsperado','')::numeric;
  v_muda_servicos boolean;
  v_pacote boolean;
  v_antes jsonb;
  v_depois jsonb;
  v_valor_antes numeric(12,2);
  v_valor_depois numeric(12,2);
  v_recebido numeric(12,2);
  v_resultado jsonb;
  v_item jsonb;
  v_ordem integer;
begin
  if v_atend is null or v_chave is null or p_operador is null or p_servicos_esperados is null
    or jsonb_typeof(p_plano->'etapas') is distinct from 'array'
    or jsonb_typeof(p_plano->'contribuicoes') is distinct from 'array'
    or jsonb_typeof(v_novos) is distinct from 'array' then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Dados da remarcacao invalidos.');
  end if;
  v_muda_servicos := jsonb_array_length(v_novos) > 0 or coalesce(array_length(v_remover,1),0) > 0;
  if not v_tira_taxi and not v_muda_servicos then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Nenhuma mudanca informada.');
  end if;

  select array_agg(distinct c.contrato_id order by c.contrato_id) into v_contratos
    from public.contrato_creditos_contexto_044 u join public.contrato_ciclos c on c.id = u.ciclo_id
    where v_atend in (u.atendimento_atual_id, u.atendimento_original_id);
  perform public.bloquear_contratos_comerciais_043(v_contratos, false);
  perform pg_advisory_xact_lock(hashtextextended('remarcacao:' || v_chave::text, 0));

  select * into v_anterior from public.atendimento_remarcacoes where chave_idempotencia = v_chave;
  if found then
    select * into v_mud from public.atendimento_remarcacao_mudancas_060 where chave_idempotencia = v_chave;
    if not found or v_anterior.hash_requisicao is distinct from p_plano->>'hashRequisicao' or v_anterior.atendimento_id is distinct from v_atend then
      return jsonb_build_object('status','erro','codigo','IDEMPOTENCIA_CONFLITANTE','mensagem','A chave ja foi usada em outra operacao.');
    end if;
    return v_anterior.resposta || jsonb_build_object('reutilizadoPorIdempotencia', true, 'valorAntes', v_mud.valor_antes,
      'valorDepois', v_mud.valor_depois, 'totalRecebido', v_mud.total_recebido, 'saldoADevolver', v_mud.saldo_a_devolver);
  end if;

  select * into v_atual from public.atendimentos where id = v_atend and status in ('agendado','confirmado') for update;
  if not found then
    return jsonb_build_object('status','erro','codigo','ATENDIMENTO_ALTERADO','mensagem','Escolha um atendimento agendado ou confirmado.');
  end if;
  select array_agg(id order by id) into v_ativos from public.atendimento_servicos where atendimento_id = v_atend and ativo;
  if v_ativos is distinct from array(select x.id from unnest(p_servicos_esperados) as x(id) order by x.id) then
    return jsonb_build_object('status','erro','codigo','ATENDIMENTO_ALTERADO','mensagem','Os servicos deste atendimento mudaram. Reabra o atendimento.');
  end if;
  select * into v_grupo from public.grupos_agendamento where id = v_atual.grupo_agendamento_id for update;
  if v_tira_taxi and v_grupo.modalidade <> 'taxidog' then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Este atendimento nao usa TaxiDog.');
  end if;
  if (p_plano->'grupo'->>'horarioChegadaComprometido') is null and v_tira_taxi then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Escolha o horario de chegada.');
  end if;

  v_pacote := public.financeiro_pacote_045(v_atend) is not null;
  if v_muda_servicos then
    if v_pacote then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Em atendimento de pacote so e possivel mudar adicionais, um por vez. O servico do pacote nao pode ser trocado.');
    end if;
    if v_atual.desconto_valor <> 0 or v_atual.valor_manual is not null
      or exists (select 1 from public.atendimento_servicos where atendimento_id = v_atend and ativo and (desconto_valor <> 0 or valor_manual is not null)) then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Este atendimento tem valor negociado ou desconto. Cancele e agende de novo para trocar servicos.');
    end if;
    if exists (select 1 from unnest(v_remover) r(id) where not exists (
        select 1 from public.atendimento_servicos s where s.id = r.id and s.atendimento_id = v_atend and s.ativo)) then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Servico a retirar nao encontrado.');
    end if;
    if exists (select 1 from public.atendimento_servicos s where s.atendimento_id = v_atend and s.ativo and not (s.id = any(v_remover))
         and s.originado_por_atendimento_servico_id = any(v_remover))
      or exists (select 1 from public.atendimento_servico_origens o where o.atendimento_servico_id = any(v_remover) or o.originado_por_atendimento_servico_id = any(v_remover))
      or exists (select 1 from public.atendimento_recomendacoes_retorno r where r.atendimento_servico_id = any(v_remover)) then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Um dos servicos tem vinculos que exigem revisao. Nada foi alterado.');
    end if;
    if exists (select 1 from jsonb_array_elements(p_plano->'etapas') x where (x->>'atendimento_servico_id')::uuid = any(v_remover))
      or exists (select 1 from jsonb_array_elements(p_plano->'contribuicoes') x where (x->>'atendimento_servico_id')::uuid = any(v_remover)) then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','O plano ainda usa um servico retirado.');
    end if;
  end if;

  v_valor_antes := v_atual.valor_final;
  select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'servicoId',s.servico_id,'nome',s.nome_snapshot,'valor',s.valor_final,'adicional',s.adicional_pacote) order by s.ordem),'[]'::jsonb)
    into v_antes from public.atendimento_servicos s where s.atendimento_id = v_atend and s.ativo;
  v_antes := jsonb_build_object('servicos', v_antes, 'modalidade', v_grupo.modalidade, 'cicloNome', v_grupo.taxidog_ciclo_nome_snapshot,
    'inicio', v_atual.inicio_operacional_planejado, 'funcionarioResponsavelId', v_atual.funcionario_responsavel_id, 'valorFinal', v_atual.valor_final);

  if v_muda_servicos then
    select coalesce(sum(s.valor_final),0) + coalesce((select sum((n->>'original')::numeric) from jsonb_array_elements(v_novos) n),0)
      into v_valor_depois from public.atendimento_servicos s where s.atendimento_id = v_atend and s.ativo and not (s.id = any(v_remover));
    if v_valor_depois is null or v_valor_depois < 0 or v_valor_depois > 99999999.99 or v_valor_depois <> round(v_valor_depois,2) then
      return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Valor total invalido.');
    end if;
    if v_total_esperado is not null and v_total_esperado <> v_valor_depois then
      return jsonb_build_object('status','erro','codigo','PRECO_ALTERADO','mensagem','O valor mudou. Confira os valores e tente de novo.');
    end if;
  else
    v_valor_depois := v_valor_antes;
  end if;

  begin
    if v_tira_taxi then
      select count(*)::integer into v_qtd from public.atendimentos where grupo_agendamento_id = v_grupo.id;
      if v_qtd = 1 then
        update public.grupos_agendamento set modalidade = 'normal', janela_transporte_id = null, janela_nome_snapshot = null,
          coleta_inicio_snapshot = null, coleta_fim_snapshot = null, operacao_inicio_snapshot = null, operacao_fim_snapshot = null,
          taxidog_ciclo_id = null, taxidog_ciclo_nome_snapshot = null, taxidog_ciclo_ordem_snapshot = null,
          taxidog_coleta_inicio_snapshot = null, taxidog_coleta_fim_snapshot = null, taxidog_conclusao_limite_snapshot = null,
          data_operacional = (p_plano->'grupo'->>'dataOperacional')::date,
          horario_chegada_comprometido = (p_plano->'grupo'->>'horarioChegadaComprometido')::timestamptz,
          retirada_prevista = (p_plano->'grupo'->>'retiradaPrevista')::timestamptz, updated_at = now()
        where id = v_grupo.id;
        update public.atendimentos set transporte = false, janela_transporte_id = null, valor_transporte = 0 where id = v_atend;
      else
        -- O TaxiDog continua para os outros pets do grupo: este atendimento passa para um grupo proprio, sem transporte.
        v_novo_grupo := gen_random_uuid();
        insert into public.grupos_agendamento (id, cliente_id, modalidade, origem, data_operacional, horario_chegada_comprometido, retirada_prevista, observacoes)
        values (v_novo_grupo, v_grupo.cliente_id, 'normal', v_grupo.origem, (p_plano->'grupo'->>'dataOperacional')::date,
          (p_plano->'grupo'->>'horarioChegadaComprometido')::timestamptz, (p_plano->'grupo'->>'retiradaPrevista')::timestamptz, v_grupo.observacoes);
        update public.atendimentos set grupo_agendamento_id = v_novo_grupo, transporte = false, janela_transporte_id = null, valor_transporte = 0 where id = v_atend;
        v_plano := jsonb_set(v_plano, '{grupoAgendamentoIdEsperado}', to_jsonb(v_novo_grupo::text));
      end if;
    end if;

    if jsonb_array_length(v_novos) > 0 then
      select coalesce(max(ordem),0) into v_ordem from public.atendimento_servicos where atendimento_id = v_atend;
      for v_item in select * from jsonb_array_elements(v_novos) loop
        v_ordem := v_ordem + 1;
        insert into public.atendimento_servicos(id, atendimento_id, servico_id, ordem, origem, nome_snapshot, preco_base_snapshot,
          valor_calculado, desconto_valor, valor_manual, valor_final, alteracao_valor_autorizada, motivo_alteracao_valor, ativo, adicional_pacote)
        values ((v_item->>'id')::uuid, v_atend, (v_item->>'servicoId')::uuid, v_ordem, 'solicitado', v_item->>'nome',
          (v_item->>'precoBase')::numeric, (v_item->>'original')::numeric, 0, null, (v_item->>'original')::numeric, false, null, true, false);
        insert into public.atendimento_servico_acrescimos(id, atendimento_servico_id, tipo, criterio, regra_preco_id,
          descricao_snapshot, valor_referencia_snapshot, acrescimo_valor, acrescimo_minutos)
        select gen_random_uuid(), (v_item->>'id')::uuid, 'preco', a.criterio, a."regraPrecoId", a."descricaoSnapshot",
          a."valorReferenciaSnapshot", a."acrescimoValor", 0
        from jsonb_to_recordset(v_item->'acrescimos') as a(criterio text, "regraPrecoId" uuid, "descricaoSnapshot" text, "valorReferenciaSnapshot" text, "acrescimoValor" numeric);
      end loop;
    end if;

    v_resultado := public.remarcar_atendimento_transacional(v_plano);
    if v_resultado->>'status' is distinct from 'remarcado' then raise exception using errcode = 'P0060'; end if;

    if coalesce(array_length(v_remover,1),0) > 0 then
      if exists (select 1 from public.atendimento_etapas where atendimento_servico_id = any(v_remover))
        or exists (select 1 from public.atendimento_etapa_contribuicoes where atendimento_servico_id = any(v_remover)) then
        raise exception 'PLANO_AINDA_REFERENCIA_SERVICO';
      end if;
      delete from public.atendimento_servico_acrescimos where atendimento_servico_id = any(v_remover);
      delete from public.atendimento_servicos where atendimento_id = v_atend and id = any(v_remover);
    end if;
    if v_muda_servicos then
      update public.atendimentos set valor_calculado = v_valor_depois, desconto_valor = 0, valor_manual = null, valor_final = v_valor_depois,
        motivo_alteracao_valor = null, alteracao_valor_autorizada = false,
        servico_id = coalesce((select s.servico_id from public.atendimento_servicos s where s.atendimento_id = v_atend and s.ativo and s.origem = 'solicitado' order by s.ordem limit 1), servico_id)
      where id = v_atend;
    end if;

    select coalesce(sum(valor),0) into v_recebido from public.atendimento_recebimentos where atendimento_id = v_atend;
    select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'servicoId',s.servico_id,'nome',s.nome_snapshot,'valor',s.valor_final,'adicional',s.adicional_pacote) order by s.ordem),'[]'::jsonb)
      into v_depois from public.atendimento_servicos s where s.atendimento_id = v_atend and s.ativo;
    v_depois := jsonb_build_object('servicos', v_depois, 'modalidade', case when v_tira_taxi then 'normal' else v_grupo.modalidade end,
      'inicio', p_plano->'atendimento'->>'inicioOperacionalPlanejado', 'funcionarioResponsavelId', p_plano->>'funcionarioResponsavelId', 'valorFinal', v_valor_depois);
    insert into public.atendimento_remarcacao_mudancas_060(chave_idempotencia, atendimento_id, mudou_transporte, mudou_servicos, antes, depois,
      valor_antes, valor_depois, total_recebido, saldo_a_devolver, registrado_por)
    values (v_chave, v_atend, v_tira_taxi, v_muda_servicos, v_antes, v_depois, v_valor_antes, v_valor_depois, v_recebido,
      case when not v_pacote and v_recebido > v_valor_depois then v_recebido - v_valor_depois else 0 end, p_operador);
  exception when sqlstate 'P0060' then
    return v_resultado;
  end;
  return v_resultado || jsonb_build_object('valorAntes', v_valor_antes, 'valorDepois', v_valor_depois, 'totalRecebido', v_recebido,
    'saldoADevolver', case when not v_pacote and v_recebido > v_valor_depois then v_recebido - v_valor_depois else 0 end);
exception when lock_not_available or deadlock_detected then
  return jsonb_build_object('status','erro','codigo','ATENDIMENTO_ALTERADO','mensagem','Outra operacao esta atualizando o atendimento. Consulte novamente.');
end;
$f$;
revoke all on function public.remarcar_com_mudancas_060(jsonb, jsonb, uuid[], uuid) from public, anon, authenticated;
grant execute on function public.remarcar_com_mudancas_060(jsonb, jsonb, uuid[], uuid) to service_role;
