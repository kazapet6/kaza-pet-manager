-- APLICADA EM PRODUÇÃO em 10/12/2026
-- ============================================================================
-- CANDIDATA (NAO APLICADA EM PRODUCAO) - Usar credito de pacote no NOVO AGENDAMENTO, com adicionais
-- Data: 10/12/2026. Branch feature/novo-agendamento-usar-credito.
--
-- O QUE FAZ
--  1) executar_reaproveitamento_i1_044: aceita 'adicionais' (lista de servicos) na intencao assinada.
--     Fluxo na MESMA transacao: reserva de credito + atendimento + adicionais; qualquer falha desfaz tudo.
--     Adicionais que exigem credito (ex.: Tosa na tesoura) so passam se o credito exigido estiver na intencao;
--     sao gravados com adicional_pacote=true e valor_final = preco base (sem desconto, sem acrescimos).
--     Outros servicos extras (avulsos) entram tambem como adicional de pacote, com o valor do plano.
--     Sem 'adicionais' a funcao se comporta EXATAMENTE como a versao atual (texto do HML, so recuo diferente).
--  2) validar_adicional_com_credito_054: suspensao tx-local ('kaza.adicional_diferido_054') usada so por (1);
--     a trava e reaplicada por UPDATE antes de a transacao terminar.
--  3) suporta_adicionais_reaproveitamento_062(): sonda usada pela Edge para liberar os adicionais na tela.
-- NAO altera: creditos, vinculos, recibos, mensageria, outras funcoes.
-- ENSAIO NO HML (10/12/2026, transacao desfeita, nada gravado): as duas funcoes compilam; guardas ADICIONAIS_INVALIDOS ok; trava 054
--   recusa adicional sem credito, recusa valor diferente do preco base, aceita com credito reservado + preco base.
--   NAO exercitado: caminho feliz completo (plano real do motor) -> repetir no HML apos aplicar, com um atendimento de teste.
-- ORDEM DE ENTREGA: 1) esta migration  2) Edge reaproveitar-credito  (a tela so mostra o bloco quando a Edge nova existe;
--   adicionais so quando esta migration existe).
-- ROLLBACK: novo_agendamento_credito_adicional_20261210_rollback.sql
-- ============================================================================
begin;
create or replace function public.validar_adicional_com_credito_054()
returns trigger language plpgsql security invoker set search_path = pg_catalog as $$
declare
  requisito uuid;
  preco numeric;
begin
  if not new.ativo then return new; end if;
  -- [062] Suspensao tx-local usada SOMENTE por executar_reaproveitamento_i1_044 enquanto cria o atendimento;
  -- a mesma funcao reaplica a trava (UPDATE) antes de terminar e desfaz tudo se falhar.
  if coalesce(current_setting('kaza.adicional_diferido_054', true),'') = 'on' then return new; end if;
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
$$;
create or replace function public.suporta_adicionais_reaproveitamento_062() returns boolean language sql immutable set search_path = pg_catalog as $$ select true $$;
revoke all on function public.suporta_adicionais_reaproveitamento_062() from public, anon, authenticated;
grant execute on function public.suporta_adicionais_reaproveitamento_062() to service_role;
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
 v_adic uuid[]:='{}'; v_total_antes numeric:=0; v_delta numeric:=0; v_ref record; v_evento uuid; v_anterior uuid; v_atendimento uuid; v_resultado jsonb; v_falha jsonb; v_seq integer; v_agora timestamptz; v_versao bigint; v_config bigint;
begin
 if jsonb_typeof(p_intencao) is distinct from 'object' or jsonb_typeof(p_plano) is distinct from 'object'
 or jsonb_typeof(p_intencao->'creditos') is distinct from 'array' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA'); end if;
 if jsonb_array_length(p_intencao->'creditos') not between 1 and 20 then return jsonb_build_object('status','invalido','codigo','QUANTIDADE_INVALIDA'); end if;
 -- [062] Servicos extras do atendimento (adicionais de pacote / avulsos), opcionais e assinados junto com a intencao.
 if p_intencao ? 'adicionais' then
  if jsonb_typeof(p_intencao->'adicionais') is distinct from 'array' or jsonb_array_length(p_intencao->'adicionais')>10 then return jsonb_build_object('status','invalido','codigo','ADICIONAIS_INVALIDOS'); end if;
  select coalesce(array_agg(x::uuid),'{}') into v_adic from jsonb_array_elements_text(p_intencao->'adicionais') x;
  if (select count(distinct a) from unnest(v_adic) a)<>coalesce(array_length(v_adic,1),0) then return jsonb_build_object('status','invalido','codigo','ADICIONAIS_INVALIDOS'); end if;
 end if;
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
 or (select count(*) from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.origem='solicitado')<>jsonb_array_length(p_intencao->'creditos')+coalesce(array_length(v_adic,1),0)
 or exists(select 1 from unnest(v_adic) a(id) where not exists(select 1 from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) where s.servico_id=a.id and s.origem='solicitado')
  or exists(select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId" where i.servico_id=a.id)) then return jsonb_build_object('status','invalido','codigo','SERVICOS_DIVERGENTES'); end if;
 -- [062] Adicional que exige credito de outro servico: o credito exigido precisa estar entre os creditos desta intencao.
 if exists(select 1 from unnest(v_adic) a(id) join public.servicos sv on sv.id=a.id where sv.exige_credito_de_servico_id is not null and not exists(
  select 1 from jsonb_to_recordset(p_intencao->'creditos') x("contratoItemId" uuid) join public.contrato_itens i on i.id=x."contratoItemId" where i.servico_id=sv.exige_credito_de_servico_id))
 then return jsonb_build_object('status','invalido','codigo','ADICIONAL_SEM_CREDITO'); end if;
 -- Servico que exige credito nao pode entrar no plano fora da lista de adicionais.
 if exists(select 1 from jsonb_to_recordset(p_plano->'servicos') s(servico_id uuid,origem text) join public.servicos sv on sv.id=s.servico_id
  where s.origem='solicitado' and sv.exige_credito_de_servico_id is not null and not (s.servico_id=any(v_adic))) then return jsonb_build_object('status','invalido','codigo','ADICIONAL_SEM_CREDITO'); end if;
 select versao into v_versao from public.agenda_versao_ocupacao where id=true;
 select versao into v_config from public.agenda_versao_configuracao where id=true;
 if v_versao is distinct from (p_intencao->>'ocupacaoAgendaVersao')::bigint or v_config is distinct from (p_plano->'grupo'->>'configuracaoVersao')::bigint then return jsonb_build_object('status','conflito','codigo','DISPONIBILIDADE_ALTERADA'); end if;
 begin
  -- [062] A trava 054 exige o credito ja reservado; ele so e reservado depois que o atendimento existe.
  -- A trava fica suspensa SOMENTE nesta chamada (tx-local) e e reaplicada logo abaixo, antes de terminar.
  if coalesce(array_length(v_adic,1),0)>0 then perform set_config('kaza.adicional_diferido_054','on',true); end if;
  v_resultado:=public.confirmar_agendamento_transacional(p_plano);
  perform set_config('kaza.adicional_diferido_054','off',true);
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
  -- [062] Adicionais: marca como adicional de pacote e reaplica a trava 054 (agora com o credito reservado).
  if coalesce(array_length(v_adic,1),0)>0 then
   begin
    select coalesce(sum(valor_final),0) into v_total_antes from public.atendimento_servicos where atendimento_id=v_atendimento and ativo and origem='solicitado';
    update public.atendimento_servicos a set adicional_pacote=true,
     valor_calculado=case when sv.exige_credito_de_servico_id is not null then sv.preco_base else a.valor_calculado end,
     desconto_valor=case when sv.exige_credito_de_servico_id is not null then 0 else a.desconto_valor end,
     valor_manual=case when sv.exige_credito_de_servico_id is not null then null else a.valor_manual end,
     valor_final=case when sv.exige_credito_de_servico_id is not null then sv.preco_base else a.valor_final end,
     alteracao_valor_autorizada=case when sv.exige_credito_de_servico_id is not null then false else a.alteracao_valor_autorizada end,
     motivo_alteracao_valor=case when sv.exige_credito_de_servico_id is not null then null else a.motivo_alteracao_valor end
    from public.servicos sv where sv.id=a.servico_id and a.atendimento_id=v_atendimento and a.ativo and a.origem='solicitado' and a.servico_id=any(v_adic);
    delete from public.atendimento_servico_acrescimos ac using public.atendimento_servicos a, public.servicos sv
     where ac.atendimento_servico_id=a.id and a.atendimento_id=v_atendimento and a.servico_id=any(v_adic) and sv.id=a.servico_id and sv.exige_credito_de_servico_id is not null;
    if (select count(*) from public.atendimento_servicos where atendimento_id=v_atendimento and ativo and adicional_pacote and servico_id=any(v_adic))<>array_length(v_adic,1) then raise exception 'ADICIONAL_NAO_GRAVADO' using errcode='P0054'; end if;
    -- o total do atendimento acompanha so a diferenca dos adicionais (transporte e demais itens ficam como estao)
    select coalesce(sum(valor_final),0)-v_total_antes into v_delta from public.atendimento_servicos where atendimento_id=v_atendimento and ativo and origem='solicitado';
    if v_delta<>0 then update public.atendimentos set valor_calculado=valor_calculado+v_delta,valor_final=valor_final+v_delta where id=v_atendimento; end if;
   exception when sqlstate 'P0054' then
    v_falha:=jsonb_build_object('status','conflito','codigo','ADICIONAL_NAO_PERMITIDO'); raise exception using errcode='P4401',message='adicional recusado pela trava 054';
   end;
  end if;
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
notify pgrst, 'reload schema';
commit;
