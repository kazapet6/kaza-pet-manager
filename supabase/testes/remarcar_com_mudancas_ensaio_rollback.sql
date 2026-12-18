-- ENSAIO (HML) da funcao remarcar_com_mudancas_060. Termina SEMPRE com erro de proposito: nada fica gravado.
-- Cenarios: A) pacote TaxiDog -> sem transporte; B) pacote tentando trocar servico (deve recusar);
-- C) avulso trocando servico com recebimento maior que o novo valor (saldo registrado, pagamento intacto);
-- D) valor esperado diferente (deve recusar); E) repeticao da mesma chave (idempotencia).
create or replace function pg_temp.plano(p_atend uuid, p_chave uuid, p_sem_taxi boolean, p_troca_de uuid, p_troca_para uuid) returns jsonb language plpgsql as $f$
declare a public.atendimentos%rowtype; g public.grupos_agendamento%rowtype; j jsonb; v bigint;
begin
  select * into a from public.atendimentos where id = p_atend; select * into g from public.grupos_agendamento where id = a.grupo_agendamento_id;
  select versao into v from public.agenda_versao_configuracao where id;
  j := jsonb_build_object('atendimentoId', a.id, 'grupoAgendamentoIdEsperado', a.grupo_agendamento_id, 'statusEsperado', a.status,
    'inicioOperacionalEsperado', a.inicio_operacional_planejado, 'funcionarioResponsavelIdEsperado', a.funcionario_responsavel_id,
    'funcionarioResponsavelId', a.funcionario_responsavel_id, 'chaveIdempotencia', p_chave, 'hashRequisicao', repeat('a', 64), 'configuracaoVersao', v,
    'grupo', jsonb_build_object('dataOperacional', g.data_operacional,
       'horarioChegadaComprometido', case when p_sem_taxi then a.inicio_operacional_planejado else g.horario_chegada_comprometido end,
       'retiradaPrevista', g.retirada_prevista,
       'taxidogCicloId', case when p_sem_taxi then null else g.taxidog_ciclo_id end,
       'taxidogCicloNomeSnapshot', case when p_sem_taxi then null else g.taxidog_ciclo_nome_snapshot end,
       'taxidogCicloOrdemSnapshot', case when p_sem_taxi then null else g.taxidog_ciclo_ordem_snapshot end,
       'taxidogColetaInicioSnapshot', case when p_sem_taxi then null else g.taxidog_coleta_inicio_snapshot end,
       'taxidogColetaFimSnapshot', case when p_sem_taxi then null else g.taxidog_coleta_fim_snapshot end,
       'taxidogConclusaoLimiteSnapshot', case when p_sem_taxi then null else g.taxidog_conclusao_limite_snapshot end),
    'atendimento', jsonb_build_object('inicioOperacionalPlanejado', a.inicio_operacional_planejado, 'conclusaoOperacionalPrevista', a.conclusao_operacional_prevista),
    'etapas', coalesce((select jsonb_agg(to_jsonb(e)) from public.atendimento_etapas e where e.atendimento_id = a.id), '[]'),
    'contribuicoes', coalesce((select jsonb_agg(to_jsonb(c)) from public.atendimento_etapa_contribuicoes c where c.atendimento_id = a.id), '[]'),
    'funcionarios', coalesce((select jsonb_agg(to_jsonb(f)) from public.atendimento_etapa_funcionarios f join public.atendimento_etapas e on e.id = f.atendimento_etapa_id where e.atendimento_id = a.id), '[]'),
    'equipamentos', coalesce((select jsonb_agg(to_jsonb(q)) from public.atendimento_etapa_equipamentos q join public.atendimento_etapas e on e.id = q.atendimento_etapa_id where e.atendimento_id = a.id), '[]'),
    'supervisoes', coalesce((select jsonb_agg(to_jsonb(s)) from public.atendimento_etapa_equipamento_supervisoes s join public.atendimento_etapa_equipamentos q on q.id = s.atendimento_etapa_equipamento_id join public.atendimento_etapas e on e.id = q.atendimento_etapa_id where e.atendimento_id = a.id), '[]'),
    'esperas', coalesce((select jsonb_agg(to_jsonb(w)) from public.atendimento_esperas w where w.atendimento_id = a.id), '[]'));
  if p_troca_de is not null then j := replace(j::text, p_troca_de::text, p_troca_para::text)::jsonb; end if;
  return j;
end $f$;

do $t$
declare
  log text := ''; r jsonb; pa uuid; pa_serv int; pa_ocor int; pa_vinc int; g1 public.grupos_agendamento%rowtype; at1 public.atendimentos%rowtype;
  av uuid := '1c24837f-079e-43bb-afb2-09f520b4a286'; sv_velho uuid; sv_velho_servico uuid; sv_novo uuid := gen_random_uuid(); serv_novo uuid;
  chave uuid; op uuid := '11111111-1111-4111-8111-111111111111'; n int; rec_antes numeric; m public.atendimento_remarcacao_mudancas_060%rowtype;
  forma text;
begin
  -- A) pacote com TaxiDog -> sem transporte
  pa := 'c7653aae-0659-4edd-a316-b8d2df9e7531'; chave := gen_random_uuid();
  select count(*) into pa_serv from public.atendimento_servicos where atendimento_id = pa and ativo;
  select count(*) into pa_ocor from public.contrato_ciclo_ocorrencias where atendimento_id = pa;
  select count(*) into pa_vinc from public.contrato_creditos_contexto_044 where atendimento_atual_id = pa;
  r := public.remarcar_com_mudancas_060(pg_temp.plano(pa, chave, true, null, null), '{"removerTaxidog":true}'::jsonb,
        array(select id from public.atendimento_servicos where atendimento_id = pa and ativo), op);
  if r->>'status' <> 'remarcado' then raise exception 'FALHA A: %', r; end if;
  select a.* into at1 from public.atendimentos a where a.id = pa; select * into g1 from public.grupos_agendamento where id = at1.grupo_agendamento_id;
  if g1.modalidade <> 'normal' or g1.taxidog_ciclo_id is not null or at1.transporte or g1.horario_chegada_comprometido is null then raise exception 'FALHA A grupo: % %', g1.modalidade, at1.transporte; end if;
  if (select count(*) from public.atendimento_servicos where atendimento_id = pa and ativo) <> pa_serv
     or (select count(*) from public.contrato_ciclo_ocorrencias where atendimento_id = pa) <> pa_ocor
     or (select count(*) from public.contrato_creditos_contexto_044 where atendimento_atual_id = pa) <> pa_vinc then raise exception 'FALHA A: servicos/credito do pacote mudaram'; end if;
  if at1.valor_final <> 55 then raise exception 'FALHA A: valor mudou %', at1.valor_final; end if;
  log := log || 'A ok (pacote sem TaxiDog; servicos, credito e valor intactos); ';
  -- E) mesma chave de novo
  r := public.remarcar_com_mudancas_060(pg_temp.plano(pa, chave, true, null, null), '{"removerTaxidog":true}'::jsonb, array(select id from public.atendimento_servicos where atendimento_id = pa and ativo), op);
  if (r->>'reutilizadoPorIdempotencia') is distinct from 'true' then raise exception 'FALHA E: %', r; end if;
  log := log || 'E ok (repeticao nao duplica); ';
  -- B) pacote tentando trocar servico
  pa := '9a4fedb9-4c28-4680-8cc7-6c83bae51280';
  r := public.remarcar_com_mudancas_060(pg_temp.plano(pa, gen_random_uuid(), true, null, null),
        jsonb_build_object('removerTaxidog', true, 'servicosRemover', jsonb_build_array((select id from public.atendimento_servicos where atendimento_id = pa and ativo order by ordem limit 1))),
        array(select id from public.atendimento_servicos where atendimento_id = pa and ativo), op);
  if r->>'codigo' <> 'PLANO_INVALIDO' then raise exception 'FALHA B: %', r; end if;
  if (select modalidade from public.grupos_agendamento where id = (select grupo_agendamento_id from public.atendimentos where id = pa)) <> 'taxidog' then raise exception 'FALHA B: alterou mesmo recusando'; end if;
  log := log || 'B ok (pacote nao troca servico, nada alterado); ';
  -- C) avulso trocando servico, com recebimento maior que o novo valor
  select id, servico_id into sv_velho, sv_velho_servico from public.atendimento_servicos where atendimento_id = av and ativo order by ordem limit 1;
  select id into serv_novo from public.servicos where id <> sv_velho_servico and ativo limit 1;
  select coalesce((select forma_pagamento from public.atendimento_recebimentos limit 1), 'dinheiro') into forma;
  insert into public.atendimento_recebimentos(atendimento_id, valor, forma_pagamento, recebido_em, data_efetiva_recebimento, registrado_por, chave_idempotencia) values (av, 80, forma, now(), (now())::date, op, gen_random_uuid());
  -- D) valor esperado errado
  r := public.remarcar_com_mudancas_060(pg_temp.plano(av, gen_random_uuid(), false, sv_velho, sv_novo),
        jsonb_build_object('servicosNovos', jsonb_build_array(jsonb_build_object('id', sv_novo, 'servicoId', serv_novo, 'nome', 'Servico novo', 'precoBase', 70, 'original', 70, 'acrescimos', '[]'::jsonb)),
          'servicosRemover', jsonb_build_array(sv_velho), 'totalEsperado', 71),
        array(select id from public.atendimento_servicos where atendimento_id = av and ativo), op);
  if r->>'codigo' <> 'PRECO_ALTERADO' then raise exception 'FALHA D: %', r; end if;
  log := log || 'D ok (valor diferente recusado); ';
  chave := gen_random_uuid();
  r := public.remarcar_com_mudancas_060(pg_temp.plano(av, chave, false, sv_velho, sv_novo),
        jsonb_build_object('servicosNovos', jsonb_build_array(jsonb_build_object('id', sv_novo, 'servicoId', serv_novo, 'nome', 'Servico novo', 'precoBase', 70, 'original', 70, 'acrescimos', '[]'::jsonb)),
          'servicosRemover', jsonb_build_array(sv_velho), 'totalEsperado', 70),
        array(select id from public.atendimento_servicos where atendimento_id = av and ativo), op);
  if r->>'status' <> 'remarcado' then raise exception 'FALHA C: %', r; end if;
  select * into at1 from public.atendimentos where id = av;
  if at1.valor_final <> 70 or at1.valor_calculado <> 70 or at1.servico_id <> serv_novo then raise exception 'FALHA C: valores/servico % % %', at1.valor_final, at1.valor_calculado, at1.servico_id; end if;
  if exists (select 1 from public.atendimento_servicos where id = sv_velho) or not exists (select 1 from public.atendimento_servicos where id = sv_novo and ativo) then raise exception 'FALHA C: servicos'; end if;
  select coalesce(sum(valor),0) into rec_antes from public.atendimento_recebimentos where atendimento_id = av;
  if rec_antes <> 80 then raise exception 'FALHA C: pagamento mexido %', rec_antes; end if;
  select * into m from public.atendimento_remarcacao_mudancas_060 where chave_idempotencia = chave;
  if not found or m.saldo_a_devolver <> 10 or m.valor_antes <> 55 or m.valor_depois <> 70 or m.total_recebido <> 80 or not m.mudou_servicos then raise exception 'FALHA C: auditoria %', to_jsonb(m); end if;
  -- recebido 80, novo valor 70 => saldo 10 (valor depois e 70 e recebido 80)
  log := log || 'C ok (servico trocado, valor 55->70, pagamento de 80 intacto, saldo registrado ' || m.saldo_a_devolver || '); ';
  raise exception 'ENSAIO_OK: %', log;
end $t$;
