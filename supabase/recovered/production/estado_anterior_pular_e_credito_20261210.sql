-- ESTADO ANTERIOR EM PRODUCAO (somente leitura, salvo em 10/12/2026 ANTES de aplicar as migrations
-- pular_banho_dia_escolhido_20261210 e novo_agendamento_credito_adicional_20261210).
-- Fonte: pg_get_functiondef no banco de producao (md5 no momento: remarcar_atendimento_transacional=39c32419e6bb822ad2462a6c0f293c1d,
-- executar_reaproveitamento_i1_044=92b57be25f6d917b6e5d914a41ac63ec, validar_adicional_com_credito_054=b22bb7e4285eece471ea7fe236caa5fd).
-- Obs.: fins de linha/recuo podem diferir do banco; o conteudo logico e o mesmo. Para voltar, execute este arquivo.
begin;
CREATE OR REPLACE FUNCTION public.remarcar_atendimento_transacional(p_plano jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_atendimento_id uuid;
  v_grupo_esperado uuid;
  v_status_esperado text;
  v_inicio_esperado timestamptz;
  v_responsavel_esperado uuid;
  v_responsavel uuid;
  v_chave uuid;
  v_hash text;
  v_configuracao bigint;
  v_configuracao_atual bigint;
  v_grupo jsonb;
  v_atendimento jsonb;
  v_etapas jsonb;
  v_contribuicoes jsonb;
  v_funcionarios jsonb;
  v_equipamentos jsonb;
  v_supervisoes jsonb;
  v_esperas jsonb;
  v_atual public.atendimentos%rowtype;
  v_grupo_atual public.grupos_agendamento%rowtype;
  v_novo_grupo_id uuid;
  v_quantidade_grupo integer;
  v_existente public.atendimento_remarcacoes%rowtype;
  v_resposta jsonb;
  v_lock bigint;
begin

 -- F044_ENTRY_LOCK_BEGIN
 perform public.bloquear_contratos_comerciais_043(ARRAY(select distinct c.contrato_id from public.contrato_credito_vinculos_044 v join public.contrato_ciclos c on c.id=v.ciclo_id where v.atendimento_id=nullif(p_plano->>'atendimentoId','')::uuid or v.atendimento_anterior_id=nullif(p_plano->>'atendimentoId','')::uuid),false);
 perform public.bloquear_contratos_comerciais_043(ARRAY(select distinct c.contrato_id from public.contrato_credito_vinculos_044 v join public.contrato_ciclos c on c.id=v.ciclo_id where v.atendimento_id=nullif(p_plano->>'atendimentoId','')::uuid or v.atendimento_anterior_id=nullif(p_plano->>'atendimentoId','')::uuid),true);
 -- F044_ENTRY_LOCK_END
 -- F043_ENTRY_LOCK_BEGIN
 perform public.bloquear_contratos_comerciais_043(ARRAY(select distinct c.contrato_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos c on c.id=o.ciclo_id where o.atendimento_id=nullif(p_plano->>'atendimentoId','')::uuid),false);
 -- Reconsulta apos eventual espera: vinculo que mudou nao fica sem protecao.
 perform public.bloquear_contratos_comerciais_043(ARRAY(select distinct c.contrato_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos c on c.id=o.ciclo_id where o.atendimento_id=nullif(p_plano->>'atendimentoId','')::uuid),true);
 -- F043_ENTRY_LOCK_END

  if jsonb_typeof(p_plano) <> 'object' then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Plano de remarcacao invalido.');
  end if;
  begin
    v_atendimento_id := (p_plano ->> 'atendimentoId')::uuid;
    v_grupo_esperado := (p_plano ->> 'grupoAgendamentoIdEsperado')::uuid;
    v_status_esperado := p_plano ->> 'statusEsperado';
    v_inicio_esperado := (p_plano ->> 'inicioOperacionalEsperado')::timestamptz;
    v_responsavel_esperado := nullif(p_plano ->> 'funcionarioResponsavelIdEsperado','')::uuid;
    v_responsavel := nullif(p_plano ->> 'funcionarioResponsavelId','')::uuid;
    v_chave := (p_plano ->> 'chaveIdempotencia')::uuid;
    v_hash := p_plano ->> 'hashRequisicao';
    v_configuracao := (p_plano ->> 'configuracaoVersao')::bigint;
    v_grupo := p_plano -> 'grupo'; v_atendimento := p_plano -> 'atendimento';
    v_etapas := p_plano -> 'etapas'; v_contribuicoes := p_plano -> 'contribuicoes';
    v_funcionarios := p_plano -> 'funcionarios'; v_equipamentos := p_plano -> 'equipamentos';
    v_supervisoes := p_plano -> 'supervisoes'; v_esperas := p_plano -> 'esperas';
  exception when others then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Campos basicos invalidos.');
  end;
  if v_hash !~ '^[0-9a-f]{64}$' or v_status_esperado not in ('agendado','confirmado')
    or jsonb_typeof(v_grupo) <> 'object' or jsonb_typeof(v_atendimento) <> 'object'
    or jsonb_typeof(v_etapas) <> 'array' or jsonb_array_length(v_etapas) = 0
    or jsonb_typeof(v_contribuicoes) <> 'array' or jsonb_typeof(v_funcionarios) <> 'array'
    or jsonb_typeof(v_equipamentos) <> 'array' or jsonb_typeof(v_supervisoes) <> 'array'
    or jsonb_typeof(v_esperas) <> 'array' then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Estrutura do plano invalida.');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('remarcacao:' || v_chave::text, 0));
  select item.* into v_existente from public.atendimento_remarcacoes item where item.chave_idempotencia = v_chave;
  if found then
    if v_existente.hash_requisicao <> v_hash then
      return jsonb_build_object('status','erro','codigo','IDEMPOTENCIA_CONFLITANTE','mensagem','A chave ja foi usada em outra remarcacao.');
    end if;
    return v_existente.resposta || jsonb_build_object('reutilizadoPorIdempotencia', true);
  end if;

  select item.* into v_atual from public.atendimentos item where item.id = v_atendimento_id for update;
  if not found or v_atual.grupo_agendamento_id <> v_grupo_esperado
    or v_atual.status <> v_status_esperado
    or v_atual.inicio_operacional_planejado is distinct from v_inicio_esperado
    or ((p_plano ? 'funcionarioResponsavelIdEsperado')
      and v_atual.funcionario_responsavel_id is distinct from v_responsavel_esperado) then
    return jsonb_build_object('status','erro','codigo','ATENDIMENTO_ALTERADO','mensagem','O atendimento foi alterado por outra operacao.');
  end if;
  if v_atual.status not in ('agendado','confirmado') then
    return jsonb_build_object('status','erro','codigo','STATUS_NAO_PERMITE_REMARCACAO','mensagem','O status atual nao permite remarcacao.');
  end if;
  -- Mantém compatibilidade durante a janela entre aplicar a migration e publicar a Edge nova.
  v_responsavel := coalesce(v_responsavel, v_atual.funcionario_responsavel_id);
  if not exists(select 1 from public.funcionarios where id = v_responsavel and ativo) then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','Escolha um funcionário responsável ativo.');
  end if;
  select versao into v_configuracao_atual from public.agenda_versao_configuracao where id for share;
  if v_configuracao_atual <> v_configuracao then
    return jsonb_build_object('status','erro','codigo','CONFIGURACAO_ALTERADA','mensagem','A configuracao mudou durante a remarcacao.','versaoConfiguracaoAtual',v_configuracao_atual);
  end if;
  select item.* into v_grupo_atual from public.grupos_agendamento item where item.id = v_grupo_esperado for update;
  select count(*)::integer into v_quantidade_grupo from public.atendimentos item where item.grupo_agendamento_id = v_grupo_esperado;

  begin
    perform pg_advisory_xact_lock(hashtextextended(v_responsavel::text, 0));
    for v_lock in select distinct lock_id from (
      select hashtextextended(item.funcionario_id::text, 0) lock_id from jsonb_to_recordset(v_funcionarios) item(funcionario_id uuid)
      union select hashtextextended(item.equipamento_unidade_id::text, 0) from jsonb_to_recordset(v_equipamentos) item(equipamento_unidade_id uuid)
    ) locks order by lock_id loop perform pg_advisory_xact_lock(v_lock); end loop;

    if v_quantidade_grupo = 1 then
      v_novo_grupo_id := v_grupo_esperado;
      update public.grupos_agendamento set
        data_operacional = (v_grupo ->> 'dataOperacional')::date,
        horario_chegada_comprometido = (v_grupo ->> 'horarioChegadaComprometido')::timestamptz,
        retirada_prevista = (v_grupo ->> 'retiradaPrevista')::timestamptz,
        janela_transporte_id = null, janela_nome_snapshot = null,
        coleta_inicio_snapshot = null, coleta_fim_snapshot = null,
        operacao_inicio_snapshot = null, operacao_fim_snapshot = null,
        taxidog_ciclo_id = (v_grupo ->> 'taxidogCicloId')::uuid,
        taxidog_ciclo_nome_snapshot = v_grupo ->> 'taxidogCicloNomeSnapshot',
        taxidog_ciclo_ordem_snapshot = (v_grupo ->> 'taxidogCicloOrdemSnapshot')::integer,
        taxidog_coleta_inicio_snapshot = (v_grupo ->> 'taxidogColetaInicioSnapshot')::time,
        taxidog_coleta_fim_snapshot = (v_grupo ->> 'taxidogColetaFimSnapshot')::time,
        taxidog_conclusao_limite_snapshot = (v_grupo ->> 'taxidogConclusaoLimiteSnapshot')::time,
        updated_at = now()
      where id = v_novo_grupo_id;
    else
      v_novo_grupo_id := gen_random_uuid();
      insert into public.grupos_agendamento (
        id, cliente_id, modalidade, origem, data_operacional,
        horario_chegada_comprometido, retirada_prevista, observacoes,
        taxidog_ciclo_id, taxidog_ciclo_nome_snapshot, taxidog_ciclo_ordem_snapshot,
        taxidog_coleta_inicio_snapshot, taxidog_coleta_fim_snapshot,
        taxidog_conclusao_limite_snapshot
      ) values (
        v_novo_grupo_id, v_grupo_atual.cliente_id, v_grupo_atual.modalidade,
        v_grupo_atual.origem, (v_grupo ->> 'dataOperacional')::date,
        (v_grupo ->> 'horarioChegadaComprometido')::timestamptz,
        (v_grupo ->> 'retiradaPrevista')::timestamptz, v_grupo_atual.observacoes,
        (v_grupo ->> 'taxidogCicloId')::uuid, v_grupo ->> 'taxidogCicloNomeSnapshot',
        (v_grupo ->> 'taxidogCicloOrdemSnapshot')::integer,
        (v_grupo ->> 'taxidogColetaInicioSnapshot')::time,
        (v_grupo ->> 'taxidogColetaFimSnapshot')::time,
        (v_grupo ->> 'taxidogConclusaoLimiteSnapshot')::time
      );
    end if;

    delete from public.atendimento_esperas where atendimento_id = v_atendimento_id;
    delete from public.atendimento_etapas where atendimento_id = v_atendimento_id;
    update public.atendimentos set grupo_agendamento_id = v_novo_grupo_id,
      janela_transporte_id = null,
      funcionario_responsavel_id = v_responsavel,
      inicio_planejado = (v_atendimento ->> 'inicioOperacionalPlanejado')::timestamptz,
      inicio_operacional_planejado = (v_atendimento ->> 'inicioOperacionalPlanejado')::timestamptz,
      conclusao_operacional_prevista = (v_atendimento ->> 'conclusaoOperacionalPrevista')::timestamptz,
      horario_chegada_comprometido = (v_grupo ->> 'horarioChegadaComprometido')::timestamptz,
      retirada_prevista = (v_grupo ->> 'retiradaPrevista')::timestamptz,
      updated_at = now() where id = v_atendimento_id;

    insert into public.atendimento_etapas (id, atendimento_id, servico_etapa_id, inicio_planejado, fim_planejado, atendimento_servico_id, nome_snapshot, ordem_snapshot, duracao_minutos_snapshot, recursos_snapshot)
    select item.id, v_atendimento_id, item.servico_etapa_id, item.inicio_planejado, item.fim_planejado, item.atendimento_servico_id, item.nome_snapshot, item.ordem_snapshot, item.duracao_minutos_snapshot, item.recursos_snapshot
    from jsonb_to_recordset(v_etapas) item(id uuid, servico_etapa_id uuid, inicio_planejado timestamptz, fim_planejado timestamptz, atendimento_servico_id uuid, nome_snapshot text, ordem_snapshot integer, duracao_minutos_snapshot integer, recursos_snapshot jsonb);
    insert into public.atendimento_etapa_contribuicoes (id, atendimento_id, atendimento_etapa_id, atendimento_servico_id, servico_etapa_origem_id, ordem, etapa_nome_snapshot, duracao_base_snapshot, duracao_calculada_snapshot, recursos_snapshot, habilitacoes_snapshot)
    select item.id, v_atendimento_id, item.atendimento_etapa_id, item.atendimento_servico_id, item.servico_etapa_origem_id, item.ordem, item.etapa_nome_snapshot, item.duracao_base_snapshot, item.duracao_calculada_snapshot, item.recursos_snapshot, item.habilitacoes_snapshot
    from jsonb_to_recordset(v_contribuicoes) item(id uuid, atendimento_etapa_id uuid, atendimento_servico_id uuid, servico_etapa_origem_id uuid, ordem integer, etapa_nome_snapshot text, duracao_base_snapshot integer, duracao_calculada_snapshot integer, recursos_snapshot jsonb, habilitacoes_snapshot jsonb);
    begin
      insert into public.atendimento_etapa_funcionarios (id, atendimento_etapa_id, funcionario_id, inicio_planejado, fim_planejado)
      select item.id, item.atendimento_etapa_id, item.funcionario_id, item.inicio_planejado, item.fim_planejado from jsonb_to_recordset(v_funcionarios) item(id uuid, atendimento_etapa_id uuid, funcionario_id uuid, inicio_planejado timestamptz, fim_planejado timestamptz);
    exception when raise_exception then
      raise exception using errcode = 'PFR01', message = 'Conflito ao reservar funcionario.';
    end;
    begin
      insert into public.atendimento_etapa_equipamentos (id, atendimento_etapa_id, equipamento_unidade_id, inicio_planejado, fim_planejado, porte_snapshot, sexo_snapshot)
      select item.id, item.atendimento_etapa_id, item.equipamento_unidade_id, item.inicio_planejado, item.fim_planejado, v_atual.pet_porte_snapshot, v_atual.pet_sexo_snapshot from jsonb_to_recordset(v_equipamentos) item(id uuid, atendimento_etapa_id uuid, equipamento_unidade_id uuid, inicio_planejado timestamptz, fim_planejado timestamptz);
    exception when raise_exception then
      raise exception using errcode = 'PFR01', message = 'Conflito ao reservar equipamento.';
    end;
    insert into public.atendimento_etapa_equipamento_supervisoes (id, atendimento_etapa_equipamento_id, funcionario_id, inicio, fim)
    select item.id, item.atendimento_etapa_equipamento_id, item.funcionario_id, item.inicio, item.fim from jsonb_to_recordset(v_supervisoes) item(id uuid, atendimento_etapa_equipamento_id uuid, funcionario_id uuid, inicio timestamptz, fim timestamptz);
    insert into public.atendimento_esperas (id, atendimento_id, etapa_anterior_id, etapa_seguinte_id, inicio, fim, motivo)
    select item.id, v_atendimento_id, item.etapa_anterior_id, item.etapa_seguinte_id, item.inicio, item.fim, item.motivo from jsonb_to_recordset(v_esperas) item(id uuid, etapa_anterior_id uuid, etapa_seguinte_id uuid, inicio timestamptz, fim timestamptz, motivo text);
    set constraints public.atend_equip_validar_cobertura_supervisao, public.atend_equip_supervisao_validar_cobertura immediate;
    set constraints public.atend_equip_validar_cobertura_supervisao, public.atend_equip_supervisao_validar_cobertura deferred;

    v_resposta := jsonb_build_object('status','remarcado','codigo','REMARCADO','atendimentoId',v_atendimento_id,'grupoAgendamentoId',v_novo_grupo_id,'funcionarioResponsavelId',v_responsavel,'dataOperacional',v_grupo ->> 'dataOperacional','horarioConfirmado',(p_plano ->> 'horarioConfirmado')::integer,'conclusaoPrevista',(p_plano ->> 'conclusaoPrevista')::integer,'versaoOcupacao',(select versao from public.agenda_versao_ocupacao where id),'reutilizadoPorIdempotencia',false);
    insert into public.atendimento_remarcacoes(chave_idempotencia, atendimento_id, hash_requisicao, grupo_agendamento_id, data_operacional, resposta)
    values(v_chave, v_atendimento_id, v_hash, v_novo_grupo_id, (v_grupo ->> 'dataOperacional')::date, v_resposta);
  exception when sqlstate 'PFR01' or exclusion_violation or unique_violation then
    return jsonb_build_object('status','erro','codigo','CONFLITO_RECURSO','mensagem','A nova programacao deixou de estar disponivel.','versaoOcupacaoAtual',(select versao from public.agenda_versao_ocupacao where id));
  when foreign_key_violation or check_violation or not_null_violation or invalid_text_representation or raise_exception then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','O plano de remarcacao nao passou pela validacao transacional.');
  end;
  return v_resposta;
end;
$function$;

CREATE OR REPLACE FUNCTION public.executar_reaproveitamento_i1_044(p_intencao jsonb, p_plano jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
 v_chave uuid; v_usuario uuid; v_contrato_id uuid; v_ciclo_id uuid; v_hash text; v_motivo text;
 v_contrato public.contratos%rowtype; v_ciclo public.contrato_ciclos%rowtype;
 v_recibo public.contrato_reaproveitamentos_044%rowtype; v_credito public.contrato_ciclo_ocorrencia_itens%rowtype;
 v_ref record; v_evento uuid; v_anterior uuid; v_atendimento uuid; v_resultado jsonb; v_falha jsonb; v_seq integer; v_agora timestamptz; v_versao bigint; v_config bigint;
begin
 if jsonb_typeof(p_intencao) is distinct from 'object' or jsonb_typeof(p_plano) is distinct from 'object'
 or jsonb_typeof(p_intencao->'creditos') is distinct from 'array' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA'); end if;
 if jsonb_array_length(p_intencao->'creditos') not between 1 and 20 then return jsonb_build_object('status','invalido','codigo','QUANTIDADE_INVALIDA'); end if;
 v_chave:=nullif(p_intencao->>'chaveIdempotencia','')::uuid; v_usuario:=nullif(p_intencao->>'usuarioId','')::uuid;
 v_contrato_id:=nullif(p_intencao->>'contratoId','')::uuid; v_ciclo_id:=nullif(p_intencao->>'cicloId','')::uuid; v_motivo:=nullif(btrim(p_intencao->>'motivo'),'');
 if v_chave is null or v_usuario is null or v_contrato_id is null or v_ciclo_id is null or v_motivo is null then return jsonb_build_object('status','invalido','codigo','IDENTIDADE_OBRIGATORIA'); end if;
 perform public.bloquear_contratos_comerciais_043(ARRAY[v_contrato_id],false);
 perform pg_advisory_xact_lock(hashtextextended('credito:reaproveitar:044:'||v_chave::text,0));
 v_hash:=md5(jsonb_build_object('intencao',p_intencao-'chaveIdempotencia','plano',p_plano)::text);
 select * into v_recibo from public.contrato_reaproveitamentos_044 where chave_idempotencia=v_chave;
 if found then
  if v_recibo.hash_intencao<>v_hash or v_recibo.usuario_id<>v_usuario then return jsonb_build_object('status','conflito','codigo','IDEMPOTENCIA_CONFLITANTE'); end if;
  return v_recibo.resposta;
 end if;
 select * into v_contrato from public.contratos where id=v_contrato_id;
 select * into v_ciclo from public.contrato_ciclos where id=v_ciclo_id for update;
 if v_contrato.id is null or v_contrato.status<>'ativo' or v_ciclo.contrato_id is distinct from v_contrato_id
 or v_ciclo.estado not in ('reservado','em_andamento') or exists(select 1 from public.contrato_ciclos where contrato_id=v_contrato_id and numero>v_ciclo.numero) then return jsonb_build_object('status','invalido','codigo','CICLO_NAO_ELEGIVEL'); end if;
 if (p_plano->'atendimento'->>'petId') is distinct from v_contrato.pet_id::text
 or (p_plano->'grupo'->>'clienteId') is distinct from v_contrato.cliente_id::text
 or (p_plano->'grupo'->>'chaveIdempotencia')::uuid is distinct from v_chave then return jsonb_build_object('status','invalido','codigo','VINCULO_INCOMPATIVEL'); end if;
 if exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"versaoEsperada" bigint,"eventoLiberacaoId" uuid)
 where x."ocorrenciaId" is null or x."contratoItemId" is null or x."versaoEsperada" is null or x."eventoLiberacaoId" is null)
 or (select count(distinct (x."ocorrenciaId",x."contratoItemId")) from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid))<>jsonb_array_length(p_intencao->'creditos') then return jsonb_build_object('status','invalido','codigo','UNIDADE_DUPLICADA_OU_INVALIDA'); end if;
 if (select count(distinct x."ocorrenciaId") from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid))<>1 then return jsonb_build_object('status','invalido','codigo','OCORRENCIAS_DIFERENTES'); end if;
 if (p_plano->'grupo'->>'modalidade') is distinct from (case when v_ciclo.modalidade_transporte_pretendida='taxidog' then 'taxidog' else 'normal' end) then return jsonb_build_object('status','invalido','codigo','MODALIDADE_INCOMPATIVEL'); end if;
 for v_ref in select * from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"versaoEsperada" bigint,"eventoLiberacaoId" uuid) order by x."ocorrenciaId",x."contratoItemId" loop
  select * into v_credito from public.contrato_ciclo_ocorrencia_itens where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId" for update;
  if not found or v_credito.ciclo_id<>v_ciclo_id then return jsonb_build_object('status','invalido','codigo','CREDITO_DE_OUTRO_CICLO'); end if;
  if v_credito.estado_comercial<>'disponivel' or v_credito.estado_comercial_versao<>v_ref."versaoEsperada" then return jsonb_build_object('status','conflito','codigo','CREDITO_NAO_DISPONIVEL'); end if;
  v_evento:=public.evento_liberacao_credito_044(v_credito.ocorrencia_id,v_credito.contrato_item_id);
  if v_evento is null or v_evento<>v_ref."eventoLiberacaoId" then return jsonb_build_object('status','invalido','codigo','LIBERACAO_NAO_COMPROVADA'); end if;
 end loop;
 -- Exatamente uma unidade de cada servico solicitado; dependencias operacionais nao criam credito.
 if exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId" group by i.servico_id having count(*)>1)
 or exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId"
 where i.contrato_id<>v_contrato_id or not exists(select 1 from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.servico_id=i.servico_id and s.origem='solicitado'))
 or (select count(*) from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.origem='solicitado')<>jsonb_array_length(p_intencao->'creditos') then return jsonb_build_object('status','invalido','codigo','SERVICOS_DIVERGENTES'); end if;
 select versao into v_versao from public.agenda_versao_ocupacao where id=true;
 select versao into v_config from public.agenda_versao_configuracao where id=true;
 if v_versao is distinct from (p_intencao->>'ocupacaoAgendaVersao')::bigint or v_config is distinct from (p_plano->'grupo'->>'configuracaoVersao')::bigint then return jsonb_build_object('status','conflito','codigo','DISPONIBILIDADE_ALTERADA'); end if;
 begin
  v_resultado:=public.confirmar_agendamento_transacional(p_plano);
  if v_resultado->>'status' is distinct from 'confirmado' or coalesce((v_resultado->>'reutilizadoPorIdempotencia')::boolean,false) then
   v_falha:=jsonb_build_object('status','conflito','codigo',case when v_resultado->>'status'='confirmado' then 'CHAVE_JA_UTILIZADA_NA_AGENDA' else coalesce(v_resultado->>'codigo','RESERVA_NAO_CONFIRMADA') end); raise exception using errcode='P4401',message='reaproveitamento abortado';
  end if;
  v_atendimento:=(v_resultado->>'atendimentoId')::uuid;
  if v_atendimento is null then raise exception 'ATENDIMENTO_NAO_CONFIRMADO' using errcode='23514'; end if;
  for v_ref in select * from jsonb_to_recordset(p_intencao->'creditos') x("ocorrenciaId" uuid,"contratoItemId" uuid,"eventoLiberacaoId" uuid) order by x."ocorrenciaId",x."contratoItemId" loop
   v_anterior:=public.atendimento_credito_044(v_ref."ocorrenciaId",v_ref."contratoItemId");
   select coalesce(max(sequencia),0)+1 into v_seq from public.contrato_credito_vinculos_044 where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId";
   insert into public.contrato_credito_vinculos_044(chave_idempotencia,ocorrencia_id,contrato_item_id,ciclo_id,sequencia,atendimento_anterior_id,atendimento_id,evento_liberacao_id,snapshot_anterior,plano_novo,criado_por)
   select v_chave,v_ref."ocorrenciaId",v_ref."contratoItemId",v_ciclo_id,v_seq,v_anterior,v_atendimento,v_ref."eventoLiberacaoId",
    jsonb_build_object('atendimento',to_jsonb(a),'grupo',to_jsonb(g),'ocorrencia',to_jsonb(o)),p_plano,v_usuario
   from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id join public.contrato_ciclo_ocorrencias o on o.id=v_ref."ocorrenciaId" where a.id=v_anterior;
   if not found then raise exception 'HISTORICO_ANTERIOR_AUSENTE' using errcode='23514'; end if;
   v_agora:=clock_timestamp();
   if exists(select 1 from public.contrato_credito_eventos where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId" and ocorrido_em>=v_agora) then raise exception 'ORDEM_TEMPORAL_EXIGE_REVISAO' using errcode='23514'; end if;
   update public.contrato_ciclo_ocorrencia_itens set estado_comercial='reservado',estado_comercial_versao=estado_comercial_versao+1,estado_comercial_atualizado_em=v_agora where ocorrencia_id=v_ref."ocorrenciaId" and contrato_item_id=v_ref."contratoItemId";
   insert into public.contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,tipo,responsavel_id,motivo,ocorrido_em)
   values(v_ref."ocorrenciaId",v_ref."contratoItemId",v_ciclo_id,v_atendimento,'disponivel','reservado','credito_reaproveitado_044',v_usuario,v_motivo,v_agora);
  end loop;
  perform public.recalcular_encerramento_ciclo_032(v_ciclo_id,v_usuario);
  v_resultado:=jsonb_build_object('status','reservado','contratoId',v_contrato_id,'cicloId',v_ciclo_id,'atendimentoId',v_atendimento,'grupoAgendamentoId',v_resultado->>'grupoAgendamentoId','creditos',p_intencao->'creditos','chaveIdempotencia',v_chave);
  insert into public.contrato_reaproveitamentos_044(chave_idempotencia,contrato_id,ciclo_id,usuario_id,hash_intencao,resposta) values(v_chave,v_contrato_id,v_ciclo_id,v_usuario,v_hash,v_resultado);
  return v_resultado;
 exception when sqlstate 'P4401' then return v_falha;
 when exclusion_violation or check_violation or unique_violation then return jsonb_build_object('status','conflito','codigo','RESERVA_NAO_CONFIRMADA','sqlstate',SQLSTATE);
 end;
exception when invalid_text_representation or numeric_value_out_of_range or sqlstate '22023' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA');
end;$function$;
REVOKE ALL ON FUNCTION public.executar_reaproveitamento_i1_044(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.validar_adicional_com_credito_054()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
declare
  requisito uuid;
  preco numeric;
begin
  if not new.ativo then return new; end if;
  select exige_credito_de_servico_id, preco_base into requisito, preco
    from public.servicos where id = new.servico_id;
  if requisito is null then return new; end if;
  if not new.adicional_pacote or not exists (
    select 1 from public.contrato_creditos_contexto_044 c
    where c.atendimento_atual_id = new.atendimento_id
      and c.servico_id = requisito and c.estado_comercial = 'reservado'
      and c.status_atendimento in ('agendado','confirmado')
  ) then
    raise exception 'Este adicional exige um crédito do serviço de pacote reservado para o atendimento.' using errcode = 'P0054';
  end if;
  if new.valor_final is distinct from preco then
    raise exception 'O valor do adicional difere do preço configurado.' using errcode = 'P0054';
  end if;
  return new;
end;
$function$;
commit;
