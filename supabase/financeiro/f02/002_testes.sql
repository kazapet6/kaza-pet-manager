-- Executar em HML isolado, após F01/F02, dentro da mesma transação revertida.
-- Usa relacionamentos comerciais existentes em HML e recebimentos sintéticos.
do $testes$
declare
  u uuid; s uuid; s2 uuid; a uuid; ca uuid; ci uuid; ct uuid; cliente text;
  antigo uuid:=gen_random_uuid(); novo uuid:=gen_random_uuid(); pacote uuid:=gen_random_uuid(); incompleto uuid:=gen_random_uuid(); retro uuid:=gen_random_uuid();
  outro_evento uuid:=gen_random_uuid(); t timestamptz;
  dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
  select id into strict u from auth.users where raw_app_meta_data->>'role'='internal' and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) order by id limit 1;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','app_metadata',jsonb_build_object('role','internal'))::text,true);
  perform set_config('request.jwt.claim.sub','',true);
  insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F02 TESTE') returning id into s;
  insert into financeiro_interno.escopos(empresa_id,unidade_id,nome) values(gen_random_uuid(),gen_random_uuid(),'F02 OUTRO') returning id into s2;
  insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por) values(s,u,'permissoes.gerir',u);
  select id into strict a from public.atendimentos order by id limit 1;
  select c.id,c.contrato_id,at.id,g.cliente_id into strict ci,ct,ca,cliente
  from public.contrato_ciclos c join public.contratos x on x.id=c.contrato_id
  join public.contrato_ciclo_ocorrencias oc on oc.ciclo_id=c.id join public.atendimentos at on at.id=oc.atendimento_id
  join public.grupos_agendamento g on g.id=at.grupo_agendamento_id
  where g.cliente_id=x.cliente_id and at.pet_id=x.pet_id
    and not exists(select 1 from public.contrato_eventos e where e.tipo='pagamento_integral_ciclo' and e.detalhes->>'cicloId'=c.id::text)
  order by c.id,at.id limit 1;
  -- T01: nenhum histórico importado nem captura enquanto inativo.
  if exists(select 1 from financeiro_interno.recebimentos_prospectivos) then raise exception 'F02 T01 histórico'; end if;
  insert into public.atendimento_recebimentos(id,atendimento_id,valor,forma_pagamento,chave_idempotencia,data_efetiva_recebimento,registrado_por)
    values(antigo,a,55,'pix',gen_random_uuid(),dia,u);
  if exists(select 1 from financeiro_interno.recebimentos_capturados) then raise exception 'F02 T01 antes corte'; end if;
  -- T02: corte restrito a permissão.
  begin
    perform financeiro_interno.ativar_corte_comercial(s2);
    raise exception 'F02 T02 ativação indevida';
  exception when insufficient_privilege then null; end;
  t:=financeiro_interno.ativar_corte_comercial(s);
  -- T03: ativação idempotente e não retroativa.
  if t is null or financeiro_interno.ativar_corte_comercial(s) is distinct from t then raise exception 'F02 T03 corte'; end if;
  if exists(select 1 from financeiro_interno.recebimentos_capturados) then raise exception 'F02 T03 backfill'; end if;
  -- T04: atualização de pagamento antigo não entra.
  update public.atendimento_recebimentos set data_efetiva_recebimento=dia where id=antigo;
  if exists(select 1 from financeiro_interno.recebimentos_capturados) then raise exception 'F02 T04 update antigo'; end if;
  -- T05: inserção e complementação de metadados simulam RPC 056.
  insert into public.atendimento_recebimentos(id,atendimento_id,valor,forma_pagamento,chave_idempotencia)
    values(novo,a,55.50,'pix',gen_random_uuid());
  if (select situacao from financeiro_interno.recebimentos_prospectivos where origem_id=novo) is distinct from 'revisao_metadados' then raise exception 'F02 T05 estado inicial'; end if;
  update public.atendimento_recebimentos set data_efetiva_recebimento=dia,registrado_por=u where id=novo;
  if not exists(select 1 from financeiro_interno.recebimentos_prospectivos where origem_id=novo and origem_tipo='atendimento' and centavos=5550 and situacao='elegivel') then raise exception 'F02 T05 final'; end if;
  if (select count(*) from financeiro_interno.recebimentos_capturados where origem_id=novo)<>1 then raise exception 'F02 T06 duplicado'; end if;
  -- T07: evento não financeiro de contrato não gera entrada.
  insert into public.contrato_eventos(id,contrato_id,tipo,detalhes,registrado_por) values(outro_evento,ct,'teste_financeiro_f02','{}',u);
  if exists(select 1 from financeiro_interno.recebimentos_capturados where origem_id=outro_evento) then raise exception 'F02 T07 evento não financeiro'; end if;
  -- T08: um recebimento integral por ciclo; não por banho.
  insert into public.contrato_eventos(id,contrato_id,tipo,detalhes,registrado_por,data_efetiva_recebimento)
    values(pacote,ct,'pagamento_integral_ciclo',jsonb_build_object('cicloId',ci,'atendimentoId',ca,'valor',176,'formaPagamento','pix','chaveIdempotencia',gen_random_uuid()),u,dia);
  update public.contrato_ciclos set situacao_financeira='pago' where id=ci;
  if not exists(select 1 from financeiro_interno.recebimentos_prospectivos where origem_id=pacote and origem_tipo='pacote' and ciclo_id=ci and cliente_id=cliente and centavos=17600 and situacao='elegivel') then raise exception 'F02 T08 pacote'; end if;
  -- T09: dados incompletos não entram automaticamente.
  insert into public.atendimento_recebimentos(id,atendimento_id,valor,forma_pagamento,chave_idempotencia)
    values(incompleto,a,15,'dinheiro',gen_random_uuid());
  if (select situacao from financeiro_interno.recebimentos_prospectivos where origem_id=incompleto) is distinct from 'revisao_metadados' then raise exception 'F02 T09 incompleto'; end if;
  -- T10: nova gravação retroativa anterior à abertura exige revisão para evitar dupla contagem do saldo inicial.
  insert into public.atendimento_recebimentos(id,atendimento_id,valor,forma_pagamento,chave_idempotencia,data_efetiva_recebimento,registrado_por)
    values(retro,a,30,'pix',gen_random_uuid(),dia-1,u);
  if (select situacao from financeiro_interno.recebimentos_prospectivos where origem_id=retro) is distinct from 'revisao_anterior_abertura' then raise exception 'F02 T10 retroativo'; end if;
  -- T11: total elegível exclui todos os anteriores e inconsistentes.
  if (select count(*) from financeiro_interno.recebimentos_prospectivos where situacao='elegivel')<>2
    or (select sum(centavos) from financeiro_interno.recebimentos_prospectivos where situacao='elegivel')<>23150 then raise exception 'F02 T11 total'; end if;
  -- T12: fronteira imutável.
  begin
    update financeiro_interno.corte_comercial set ativado_em=t-interval '1 day' where escopo_id=s;
    raise exception 'F02 T12 corte alterado';
  exception when object_not_in_prerequisite_state then null; end;
  -- T13: nenhuma movimentação do livro ou alteração histórica automática.
  if exists(select 1 from financeiro_interno.lancamentos where escopo_id=s) then raise exception 'F02 T13 livro'; end if;
  -- T14: sem acesso direto de clientes da API.
  if exists(select 1 from unnest(array['anon','authenticated','service_role']) as roles(papel)
    where has_table_privilege(papel,'financeiro_interno.recebimentos_prospectivos','SELECT')
      or has_table_privilege(papel,'financeiro_interno.recebimentos_capturados','INSERT')
      or has_function_privilege(papel,'financeiro_interno.ativar_corte_comercial(uuid)','EXECUTE')) then raise exception 'F02 T14 ACL'; end if;
  raise notice 'PASS F02 T01-T14; rollback externo obrigatório';
end
$testes$;
