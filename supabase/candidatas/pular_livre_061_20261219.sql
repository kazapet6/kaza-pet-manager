-- ============================================================================
-- ITEM 4 (HML): Remarcar e Pular banho viram uma acao so, com data livre.
-- Cria planejar_pulo_dia_escolhido_061 e confirmar_pulo_dia_escolhido_061 (copias da 060 com 3 mudancas):
--  1) a data pode ser de QUALQUER semana depois da semana do banho; cada semana de distancia usa 1 pulo;
--  2) as ocorrencias seguintes andam 7*semanas dias (mantem dia da semana e horario fixos);
--  3) limite de 2 pulos por ciclo para todos (sem autorizacao de administrador), devolvendo PULO_LIMITE com motivo.
-- A 060 (semana seguinte) continua existindo, intacta. Nenhum dado existente e alterado.
-- Contagem de pulos: soma o campo 'pulos' dos eventos banho_pulado (eventos antigos sem o campo contam 1).
-- Rollback: pular_banho_dia_escolhido_061_rollback.sql
-- ============================================================================
begin;
-- Pre-requisitos da 060 que o HML ainda nao tinha (idempotentes): remarcacao interna com 'silencioso', regra da semana civil e proxima_data_pulo_060.
CREATE OR REPLACE FUNCTION public.remarcar_atendimento_pulo_interno_059(p_plano jsonb)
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
    values(v_chave, v_atendimento_id, v_hash, v_novo_grupo_id, (v_grupo ->> 'dataOperacional')::date,
      -- 060: ocorrencias deslocadas (+7 dias) nao disparam AGENDAMENTO_REMARCADO: a captura so considera status 'remarcado'.
      case when coalesce((p_plano ->> 'silencioso')::boolean,false) then v_resposta || jsonb_build_object('status','remarcado_pulo') else v_resposta end);
  exception when sqlstate 'PFR01' or exclusion_violation or unique_violation then
    return jsonb_build_object('status','erro','codigo','CONFLITO_RECURSO','mensagem','A nova programacao deixou de estar disponivel.','versaoOcupacaoAtual',(select versao from public.agenda_versao_ocupacao where id));
  when foreign_key_violation or check_violation or not_null_violation or invalid_text_representation or raise_exception then
    return jsonb_build_object('status','erro','codigo','PLANO_INVALIDO','mensagem','O plano de remarcacao nao passou pela validacao transacional.');
  end;
  return v_resposta;
end;
$function$
;
REVOKE ALL ON FUNCTION public.remarcar_atendimento_pulo_interno_059(jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- ============================================================================
-- 2) Remarcar de pacote: somente dentro da mesma semana civil (segunda a domingo).
-- ============================================================================
do $patch$
declare v_src text; v_def text; v_ancora text := 'select item.* into v_grupo_atual from public.grupos_agendamento item where item.id = v_grupo_esperado for update;';
 v_bloco text := E'\n\n  -- 059: a remarcacao normal de pacote nao pode atravessar a semana civil.\n  if (exists(select 1 from public.contrato_ciclo_ocorrencias where atendimento_id=v_atendimento_id)\n      or exists(select 1 from public.contrato_credito_vinculos_044 where atendimento_id=v_atendimento_id))\n     and date_trunc(''week'', v_grupo_atual.data_operacional::timestamp)\n       is distinct from date_trunc(''week'', ((v_grupo ->> ''dataOperacional'')::date)::timestamp) then\n    return jsonb_build_object(''status'',''erro'',''codigo'',''REMARCACAO_FORA_DA_SEMANA'',''mensagem'',''Remarque o banho dentro da mesma semana. Para a semana seguinte, use Pular banho.'');\n  end if;';
begin
  select p.prosrc into v_src from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='remarcar_atendimento_transacional' and pg_get_function_identity_arguments(p.oid)='p_plano jsonb';
  if v_src is null then raise exception 'remarcar_atendimento_transacional ausente'; end if;
  if position('REMARCACAO_FORA_DA_SEMANA' in v_src)>0 then return; end if;          -- ja aplicado
  if length(v_src)-length(replace(v_src,v_ancora,''))<>length(v_ancora) then raise exception 'ancora da remarcacao nao encontrada exatamente uma vez'; end if;
  select pg_get_functiondef(p.oid) into v_def from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='remarcar_atendimento_transacional' and pg_get_function_identity_arguments(p.oid)='p_plano jsonb';
  v_def:=replace(v_def,v_ancora,v_ancora||v_bloco);
  execute v_def;
end $patch$;
-- ============================================================================
-- 3) Data da rotina na semana seguinte (segunda a domingo) a partir de uma data.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.proxima_data_pulo_060(p_data date, p_dia_fixo int)
RETURNS date LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'pg_catalog' AS $fn$
 SELECT CASE WHEN p_dia_fixo BETWEEN 0 AND 6
  THEN date_trunc('week',p_data::timestamp)::date + 7 + ((p_dia_fixo+6)%7) ELSE NULL END
$fn$;
REVOKE ALL ON FUNCTION public.proxima_data_pulo_060(date,int) FROM PUBLIC,anon,authenticated,service_role;


-- Funcoes novas da 061:
CREATE OR REPLACE FUNCTION public.planejar_pulo_dia_escolhido_061(p_atendimento_id uuid,p_usuario_id uuid,p_inicio_esperado timestamptz,p_autorizado boolean,p_data_escolhida date,p_horario time)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog' AS $fn$
DECLARE c public.contrato_ciclos%rowtype; ct public.contratos%rowtype; a public.atendimentos%rowtype; o public.contrato_ciclo_ocorrencias%rowtype; g public.grupos_agendamento%rowtype;
 n int; dias int; semanas int; alvos jsonb; fim date; exige boolean;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_usuario_id AND raw_app_meta_data->>'role'='internal') THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Operador inválido.'); END IF;
 SELECT * INTO a FROM public.atendimentos WHERE id=p_atendimento_id;
 IF NOT FOUND OR a.status NOT IN ('agendado','confirmado') OR a.inicio_operacional_planejado IS DISTINCT FROM p_inicio_esperado THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','O atendimento foi alterado. Atualize a agenda.'); END IF;
 SELECT * INTO o FROM public.contrato_ciclo_ocorrencias WHERE atendimento_id=a.id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Atendimento não pertence à sequência original do pacote.'); END IF;
 SELECT * INTO c FROM public.contrato_ciclos WHERE id=o.ciclo_id;
 SELECT * INTO ct FROM public.contratos WHERE id=c.contrato_id;
 SELECT * INTO g FROM public.grupos_agendamento WHERE id=a.grupo_agendamento_id;
 IF c.estado NOT IN ('reservado','em_andamento') OR c.materializacao_estado<>'materializado' OR ct.status<>'ativo' OR EXISTS(SELECT 1 FROM public.contrato_ciclos x WHERE x.contrato_id=ct.id AND x.numero>c.numero) THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Somente o ciclo vigente e materializado pode ser prorrogado.'); END IF;
 -- Dia escolhido: somente a semana civil (segunda a domingo) seguinte à do banho que será pulado.
 IF p_data_escolhida IS NULL OR p_horario IS NULL THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_DATA_INVALIDA','mensagem','Escolha um dia e um horário.'); END IF;
 -- 061: qualquer semana DEPOIS da semana do banho; cada semana de distancia usa 1 pulo do ciclo.
 semanas := (date_trunc('week',p_data_escolhida::timestamp)::date - date_trunc('week',g.data_operacional::timestamp)::date)/7;
 IF semanas < 1 THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_DATA_INVALIDA','mensagem','Para a mesma semana use a remarcação.'); END IF;
 SELECT coalesce(sum(coalesce((detalhes->>'pulos')::int,1)),0) INTO n FROM public.contrato_eventos WHERE contrato_id=ct.id AND tipo='banho_pulado' AND detalhes->>'cicloId'=c.id::text;
 exige := false;
 -- DECISAO ASSUMIDA 4: acima do limite bloqueia para todos (sem autorizacao de administrador nesta janela). Limite = 2 por ciclo.
 IF n + semanas > 2 THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_LIMITE','pulosUsados',n,'pulosNecessarios',semanas,'limite',2,
   'mensagem','Bloqueado: passa do limite de pulos do ciclo ('||n||' de 2 usados; esta data usaria '||semanas||').'); END IF;
 SELECT min(CASE intervalo_unidade WHEN 'semana' THEN intervalo_quantidade*7 WHEN 'dia' THEN intervalo_quantidade END) INTO dias FROM public.contrato_itens WHERE contrato_id=ct.id AND lower(btrim(servico_nome_snapshot))='banho';
 IF dias IS NULL OR dias NOT IN (7,14) THEN RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Periodicidade não compatível com o pulo semanal/quinzenal.'); END IF;
 IF EXISTS(SELECT 1 FROM public.contrato_ciclo_ocorrencias x LEFT JOIN public.atendimentos at ON at.id=x.atendimento_id
  WHERE x.ciclo_id=c.id AND x.ordem>=o.ordem AND (x.estado<>'materializada' OR at.status IS NULL OR at.status NOT IN ('agendado','confirmado')
   OR EXISTS(SELECT 1 FROM public.contrato_credito_vinculos_044 v WHERE v.ciclo_id=c.id AND (v.atendimento_id=at.id OR v.atendimento_anterior_id=at.id))
   OR NOT EXISTS(SELECT 1 FROM public.contrato_ciclo_ocorrencia_itens u JOIN public.contrato_itens i ON i.id=u.contrato_item_id WHERE u.ocorrencia_id=x.id AND lower(btrim(i.servico_nome_snapshot))='banho' AND u.estado_comercial='reservado')
   OR EXISTS(SELECT 1 FROM public.contrato_ciclo_ocorrencia_itens u WHERE u.ocorrencia_id=x.id AND u.estado_comercial<>'reservado'))) THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Há atendimentos ou créditos posteriores que exigem revisão antes do pulo.'); END IF;
 -- Só a ocorrência pulada vai ao dia/horário escolhidos; as seguintes ainda não realizadas andam para a
 -- semana seguinte à sua, mantendo dia da semana e horário fixos da rotina.
 SELECT jsonb_agg(jsonb_build_object('ordem',x.ordem,'ocorrenciaId',x.id,'atendimentoId',at.id,'grupoId',at.grupo_agendamento_id,'petId',at.pet_id,'status',at.status,
   'inicioEsperado',at.inicio_operacional_planejado,'responsavelAtual',at.funcionario_responsavel_id,'dataAnterior',ga.data_operacional,
   'dataNova',CASE WHEN x.ordem=o.ordem THEN p_data_escolhida ELSE public.proxima_data_pulo_060(ga.data_operacional,c.dia_semana_pretendido::int)+7*(semanas-1) END,
   'horarioNovo',CASE WHEN x.ordem=o.ordem THEN to_char(p_horario,'HH24:MI') ELSE to_char(c.horario_pretendido,'HH24:MI') END,
   'escolhido',x.ordem=o.ordem) ORDER BY x.ordem)
 INTO alvos FROM public.contrato_ciclo_ocorrencias x JOIN public.atendimentos at ON at.id=x.atendimento_id JOIN public.grupos_agendamento ga ON ga.id=at.grupo_agendamento_id WHERE x.ciclo_id=c.id AND x.ordem>=o.ordem;
 IF alvos IS NULL OR EXISTS(SELECT 1 FROM jsonb_array_elements(alvos) t WHERE (t->>'dataNova') IS NULL OR (t->>'dataNova')::date<=(t->>'dataAnterior')::date) THEN
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','O recálculo anteciparia um atendimento já postergado. Revise a rotina.'); END IF;
 SELECT max(d) INTO fim FROM (SELECT (t->>'dataNova')::date d FROM jsonb_array_elements(alvos) t
   UNION ALL SELECT x.data_operacional FROM public.contrato_ciclo_ocorrencias x WHERE x.ciclo_id=c.id AND x.ordem<o.ordem) z;
 RETURN jsonb_build_object('status','planejado','cicloId',c.id,'contratoId',ct.id,'numeroPulo',n+semanas,'pulosUsados',n+semanas,'semanas',semanas,'exigeAdmin',false,'periodicidadeDias',dias,
  'modalidade',c.modalidade_transporte_pretendida,'horarioFixo',c.horario_pretendido,'cicloTaxidogId',c.taxidog_ciclo_id_pretendido,'responsavelPadrao',c.funcionario_responsavel_padrao_id,
  'dataEscolhida',p_data_escolhida,'horarioEscolhido',to_char(p_horario,'HH24:MI'),'cicloTermina',fim,
  'configuracaoVersao',(SELECT versao FROM public.agenda_versao_configuracao WHERE id),'ocupacaoVersao',(SELECT versao FROM public.agenda_versao_ocupacao WHERE id),'alvos',alvos);
END;$fn$;
REVOKE ALL ON FUNCTION public.planejar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,boolean,date,time) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.planejar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,boolean,date,time) TO service_role;

-- ============================================================================
-- 5) Confirmação: uma transação, bloqueio comercial, idempotente, tudo ou nada.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.confirmar_pulo_dia_escolhido_061(p_atendimento_id uuid,p_usuario_id uuid,p_inicio_esperado timestamptz,p_chave uuid,p_motivo text,p_autorizado boolean,p_data_escolhida date,p_horario time,p_contexto jsonb,p_planos jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $fn$
DECLARE ctx jsonb; alvo jsonb; plano jsonb; resultado jsonb; anterior jsonb; contrato uuid; ciclo uuid; o uuid; at uuid; n int; v bigint; resposta jsonb; a public.atendimentos%rowtype;
 data_atual text; horario_min int; primeira int;
BEGIN
 IF p_chave IS NULL OR p_inicio_esperado IS NULL OR p_data_escolhida IS NULL OR p_horario IS NULL OR nullif(btrim(p_motivo),'') IS NULL OR length(p_motivo)>500 OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_usuario_id AND raw_app_meta_data->>'role'='internal') THEN
   RETURN jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Intenção de pulo inválida.');
 END IF;
 SELECT c.contrato_id INTO contrato FROM public.contrato_ciclo_ocorrencias o1 JOIN public.contrato_ciclos c ON c.id=o1.ciclo_id WHERE o1.atendimento_id=p_atendimento_id;
 IF contrato IS NULL THEN RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Atendimento não pertence à rotina de um pacote.'); END IF;
 PERFORM public.bloquear_contratos_comerciais_043(ARRAY[contrato],false);
 PERFORM public.bloquear_contratos_comerciais_043(ARRAY[contrato],true);
 PERFORM pg_advisory_xact_lock(hashtextextended('pulo:060:'||p_chave::text,0));
 -- Idempotência: a mesma requisição devolve o recibo e não desloca de novo.
 SELECT detalhes INTO anterior FROM public.contrato_eventos WHERE contrato_id=contrato AND tipo='banho_pulado' AND detalhes->>'chaveIdempotencia'=p_chave::text;
 IF FOUND THEN
   IF anterior->>'atendimentoId'<>p_atendimento_id::text OR (anterior->>'inicioEsperado')::timestamptz IS DISTINCT FROM p_inicio_esperado OR anterior->>'usuarioId'<>p_usuario_id::text OR anterior->>'motivo'<>btrim(p_motivo) THEN RETURN jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Chave de pulo já utilizada.'); END IF;
   RETURN (anterior->'resposta')||jsonb_build_object('reutilizado',true);
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('agenda:ocupacao',0));
 PERFORM 1 FROM public.agenda_versao_configuracao WHERE id FOR SHARE;
 PERFORM 1 FROM public.agenda_versao_ocupacao WHERE id FOR UPDATE;
 ctx:=public.planejar_pulo_dia_escolhido_061(p_atendimento_id,p_usuario_id,p_inicio_esperado,p_autorizado,p_data_escolhida,p_horario);
 IF ctx->>'status'<>'planejado' THEN RETURN ctx; END IF;
 IF ctx IS DISTINCT FROM p_contexto OR jsonb_typeof(p_planos) IS DISTINCT FROM 'array' OR jsonb_array_length(p_planos)<>jsonb_array_length(ctx->'alvos') THEN
   RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Agenda alterada ou plano incompleto. Nenhum atendimento foi movido.');
 END IF;
 ciclo:=(ctx->>'cicloId')::uuid;
 n:=(ctx->>'numeroPulo')::int;
 SELECT min((value->>'ordem')::int) INTO primeira FROM jsonb_array_elements(ctx->'alvos');
 BEGIN
  -- A ordem inversa libera os horários dos próprios atendimentos que ainda serão movidos.
  FOR alvo IN SELECT value FROM jsonb_array_elements(ctx->'alvos') ORDER BY (value->>'ordem')::int DESC LOOP
   at:=(alvo->>'atendimentoId')::uuid; o:=(alvo->>'ocorrenciaId')::uuid; data_atual:=alvo->>'dataNova';
   horario_min:=(extract(hour from (alvo->>'horarioNovo')::time)*60+extract(minute from (alvo->>'horarioNovo')::time))::int;
   SELECT value INTO STRICT plano FROM jsonb_array_elements(p_planos) WHERE value->>'atendimentoId'=at::text;
   IF plano->>'grupoAgendamentoIdEsperado' IS DISTINCT FROM alvo->>'grupoId'
     OR plano->>'statusEsperado' IS DISTINCT FROM alvo->>'status'
     OR (plano->>'inicioOperacionalEsperado')::timestamptz IS DISTINCT FROM (alvo->>'inicioEsperado')::timestamptz
     OR plano#>>'{grupo,dataOperacional}' IS DISTINCT FROM alvo->>'dataNova'
     OR plano->>'funcionarioResponsavelId' IS DISTINCT FROM ctx->>'responsavelPadrao'
     OR (plano->>'configuracaoVersao')::bigint IS DISTINCT FROM (ctx->>'configuracaoVersao')::bigint
     OR plano#>>'{grupo,taxidogCicloId}' IS DISTINCT FROM ctx->>'cicloTaxidogId'
     OR jsonb_typeof(plano->'planoMotor') IS DISTINCT FROM 'object'
     OR NOT EXISTS(SELECT 1 FROM public.atendimento_servicos WHERE atendimento_id=at AND ativo)
     OR EXISTS(SELECT 1 FROM jsonb_array_elements(plano->'etapas') e WHERE NOT EXISTS(SELECT 1 FROM public.atendimento_servicos s WHERE s.id=(e->>'atendimento_servico_id')::uuid AND s.atendimento_id=at AND s.ativo))
     OR EXISTS(SELECT 1 FROM jsonb_array_elements(plano->'contribuicoes') e WHERE NOT EXISTS(SELECT 1 FROM public.atendimento_servicos s WHERE s.id=(e->>'atendimento_servico_id')::uuid AND s.atendimento_id=at AND s.ativo))
     OR (ctx->>'modalidade'='taxidog' AND (plano#>>'{grupo,taxidogColetaInicioSnapshot}')::time IS DISTINCT FROM (alvo->>'horarioNovo')::time)
     OR (ctx->>'modalidade'='sem_transporte' AND (plano->>'horarioConfirmado')::int IS DISTINCT FROM horario_min)
   THEN RAISE EXCEPTION 'PLANO_PULO_INVALIDO'; END IF;
   -- Mensagem ao cliente: somente a ocorrência pulada gera AGENDAMENTO_REMARCADO.
   -- As deslocadas +7 dias gravam o histórico de datas, mas sem acionar a captura de mensagens.
   plano:=plano||jsonb_build_object('silencioso',(alvo->>'ordem')::int<>primeira);
   resultado:=public.remarcar_atendimento_pulo_interno_059(plano);
   IF resultado->>'status'<>'remarcado' OR coalesce((resultado->>'reutilizadoPorIdempotencia')::boolean,false) THEN RAISE EXCEPTION 'PULO_CONFLITO'; END IF;
   UPDATE public.contrato_ciclo_ocorrencias SET data_operacional=(alvo->>'dataNova')::date,
     horario_apresentado=make_time((plano->>'horarioConfirmado')::int/60,(plano->>'horarioConfirmado')::int%60,0),
     inicio_operacional=(plano#>>'{atendimento,inicioOperacionalPlanejado}')::timestamptz,
     conclusao_prevista=(plano#>>'{atendimento,conclusaoOperacionalPrevista}')::timestamptz,
     taxidog_ciclo_id=nullif(plano#>>'{grupo,taxidogCicloId}','')::uuid,
     plano_operacional=plano->'planoMotor'
   WHERE id=o AND ciclo_id=ciclo AND atendimento_id=at;
   IF NOT FOUND THEN RAISE EXCEPTION 'PULO_OCORRENCIA_ALTERADA'; END IF;
  END LOOP;
  SELECT versao INTO v FROM public.agenda_versao_ocupacao WHERE id;
  -- A ancora pretendida precisa continuar no dia da semana fixo da rotina (restricao contrato_ciclos_check):
  -- usa o dia fixo da semana da primeira ocorrencia. O fim do ciclo e a renovacao leem as datas das ocorrencias.
  UPDATE public.contrato_ciclos SET data_ancora_pretendida=(SELECT date_trunc('week',data_operacional::timestamp)::date FROM public.contrato_ciclo_ocorrencias WHERE ciclo_id=ciclo ORDER BY ordem LIMIT 1)+((dia_semana_pretendido+6)%7),ocupacao_agenda_versao=v WHERE id=ciclo;
  SELECT * INTO a FROM public.atendimentos WHERE id=p_atendimento_id;
  resposta:=jsonb_build_object('status','atualizado','atendimentoId',a.id,'statusAnterior',a.status,'statusAtual',a.status,'reutilizado',false,'atendimentosMovidos',jsonb_array_length(ctx->'alvos'),
    'dataEscolhida',p_data_escolhida,'horarioEscolhido',to_char(p_horario,'HH24:MI'),'pulosUsados',n,'dataFinal',(SELECT max(data_operacional) FROM public.contrato_ciclo_ocorrencias WHERE ciclo_id=ciclo));
  INSERT INTO public.contrato_eventos(contrato_id,tipo,detalhes,registrado_por) VALUES(contrato,'banho_pulado',jsonb_build_object('atendimentoId',p_atendimento_id,'cicloId',ciclo,'numeroPulo',n,'pulos',(ctx->>'semanas')::int,'motivo',btrim(p_motivo),'usuarioId',p_usuario_id,'inicioEsperado',p_inicio_esperado,'chaveIdempotencia',p_chave,'regra','dia_escolhido_061','dataEscolhida',p_data_escolhida,'horarioEscolhido',to_char(p_horario,'HH24:MI'),'alvos',ctx->'alvos','resposta',resposta),p_usuario_id);
  RETURN resposta;
 EXCEPTION WHEN OTHERS THEN
  -- Subtransação: qualquer falha desfaz a sequência inteira (nada parcial).
  IF SQLERRM='PULO_CONFLITO' OR SQLSTATE IN ('PFR01','23P01','23505') THEN
   RETURN jsonb_build_object('status','invalido','codigo','PULO_CONFLITO','mensagem','Não há horário livre em '||coalesce(to_char(data_atual::date,'DD/MM/YYYY'),'uma das datas')||'. Nada foi alterado.','dataConflito',data_atual);
  END IF;
  RETURN jsonb_build_object('status','invalido','codigo','PULO_INDISPONIVEL','mensagem','Não foi possível reprogramar todos os atendimentos. Nenhuma reserva ou crédito foi alterado.','codigoTecnico',SQLSTATE);
 END;
END;$fn$;
REVOKE ALL ON FUNCTION public.confirmar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,uuid,text,boolean,date,time,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,uuid,text,boolean,date,time,jsonb,jsonb) TO service_role;

commit;
