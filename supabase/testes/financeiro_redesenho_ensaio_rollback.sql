-- ENSAIO do redesenho do Financeiro (só HML): chave geral, interruptores, A receber, histórico, série do DRE.
-- Tudo é desfeito no fim (raise exception). A mensagem de erro lista "OK ..." por verificação; qualquer "FALHA" = problema.
do $t$
declare v text := ''; u uuid := '11111111-1111-4111-8111-111111111111'; r jsonb; ev uuid; cic uuid; cic2 uuid; rasc uuid; e text; ok boolean;
  emp uuid := '9fe00000-0000-4000-8000-000000000001'; uni uuid := '9fc00000-0000-4000-8000-000000000001'; uid uuid := (select id from auth.users limit 1); n1 int; ld date; dv date; z record;
begin
  update public.financeiro_config set valor = 'false'::jsonb where financeiro_config.chave = 'piloto_somente_liberados';
  -- 1) a chave geral nasce desligada e bloqueia geração e envio
  v := v || case when not public.financeiro_cobranca_geral() then 'OK ' else 'FALHA ' end || 'geral_nasce_desligada; ';
  select c.id into cic from public.contrato_ciclos c join public.contratos ct on ct.id = c.contrato_id
    where ct.cliente_id = 'CLI-990001' and c.situacao_financeira = 'pendente' and ct.status = 'ativo' and c.estado <> 'cancelado' order by c.id limit 1;
  update public.contrato_ciclos set data_ancora_pretendida = date '2026-11-28' + ((dia_semana_pretendido - extract(dow from date '2026-11-28')::int + 7) % 7) where id = cic;
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde = '2026-01-01' where evento_codigo like 'COBRANCA\_%';
  r := public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z');
  v := v || case when r->>'status' = 'desligada' and (r->>'criados')::int = 0 then 'OK ' else 'FALHA ' || r::text || ' ' end || 'geral_desligada_nao_gera_eventos; ';
  update public.financeiro_config set valor = 'true'::jsonb where financeiro_config.chave = 'cobranca_geral_ligada';
  r := public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z');
  select id into ev from mensageria_interna.whatsapp_outbox_eventos where evento_codigo = 'COBRANCA_DIVIDA_DIARIA' order by registrado_em desc limit 1;
  v := v || case when (r->>'criados')::int >= 1 and public.financeiro_cobranca_avaliar(ev, '2026-12-28 12:30Z')->>'ok' = 'true' then 'OK ' else 'FALHA ' || r::text || ' ' end || 'geral_ligada_gera_e_libera; ';
  update public.financeiro_config set valor = 'false'::jsonb where financeiro_config.chave = 'cobranca_geral_ligada';
  v := v || case when public.financeiro_cobranca_avaliar(ev, '2026-12-28 12:30Z')->>'motivo' = 'COBRANCA_GERAL_DESLIGADA' then 'OK ' else 'FALHA ' end || 'geral_desligada_nao_libera_envio; ';
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde = null where evento_codigo like 'COBRANCA\_%';
  -- 2) interruptores respeitam os pré-requisitos
  r := public.financeiro_cobranca_geral_definir(u, true);
  v := v || case when r->>'codigo' = 'PRE_REQUISITO' and r->>'mensagem' like 'Ainda falta:%' and not public.financeiro_cobranca_geral() then 'OK ' else 'FALHA ' || r::text || ' ' end || 'geral_nao_liga_sem_pre_requisito; ';
  r := public.financeiro_cobranca_regra_definir(u, 'COBRANCA_DIVIDA_DIARIA', true);
  v := v || case when r->>'codigo' = 'PRE_REQUISITO' then 'OK ' else 'FALHA ' || r::text || ' ' end || 'regra_nao_liga_sem_modelo; ';
  v := v || case when public.financeiro_cobranca_regra_definir(u, 'PACOTE_ATIVADO', true)->>'codigo' = 'REGRA_INVALIDA' then 'OK ' else 'FALHA ' end || 'regra_desconhecida_recusada; ';
  r := public.financeiro_cobranca_painel();
  v := v || case when jsonb_array_length(r->'checklist') = 5 and jsonb_array_length(r->'regras') = 4 and (r->>'geral')::boolean = false and (r->>'feriado')::boolean then 'OK ' else 'FALHA ' end || 'painel_checklist_5_regras_4; ';
  r := public.financeiro_feriado_definir(u, false);
  ok := r->>'status' = 'ok' and not (public.financeiro_cobranca_painel()->>'feriado')::boolean;
  r := public.financeiro_feriado_definir(u, true);
  v := v || case when ok and r->>'status' = 'ok' and (public.financeiro_cobranca_painel()->>'feriado')::boolean then 'OK ' else 'FALHA ' end || 'feriado_interruptor; ';
  -- 3) tudo pronto: liga as 4 regras (mesma ativação conferida da Mensageria) e depois a chave geral
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated', 'app_metadata', jsonb_build_object('role','internal','whatsapp_admin',true))::text, true);
  -- o HML tem regras de mais de uma empresa/unidade de teste: prepara todas (a checagem exige todas prontas)
  for z in select distinct empresa_id, unidade_id from mensageria_interna.whatsapp_regras_evento where evento_codigo like 'COBRANCA%' loop
  insert into mensageria_interna.whatsapp_outbox_config(empresa_id, unidade_id, modo, inicio_em) values (z.empresa_id, z.unidade_id, 'comercial', '2026-01-01') on conflict do nothing;
  insert into mensageria_interna.acessos_unidades(usuario_id, empresa_id, unidade_id) values (uid, z.empresa_id, z.unidade_id) on conflict do nothing;
  foreach e in array array['COBRANCA_PACOTE_LEMBRETE', 'COBRANCA_PACOTE_VENCIMENTO', 'COBRANCA_DIVIDA_DIARIA', 'COBRANCA_RESPOSTA_RECEBIDA'] loop
    insert into mensageria_interna.whatsapp_editor_rascunhos(empresa_id, unidade_id, evento_codigo, nome, versao, texto, operador_id) values (z.empresa_id, z.unidade_id, e, 'ensaio ' || e, 1,
      case when e = 'COBRANCA_DIVIDA_DIARIA' then 'Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Identificamos {{QTD_PENDENCIAS}} pendência(s) em aberto, no total de {{VALOR_TOTAL}}, a mais antiga com vencimento em {{DATA_VENCIMENTO_MAIS_ANTIGO}}.'
           when e = 'COBRANCA_RESPOSTA_RECEBIDA' then 'Olá, {{NOME_CLIENTE}}! Recebemos sua resposta sobre a cobrança.'
           else 'Olá, {{NOME_CLIENTE}}! O pagamento de {{VALOR_PACOTE}} vence em {{DATA_VENCIMENTO}}.' end, uid) returning id into rasc;
    insert into mensageria_interna.whatsapp_editor_publicacoes(rascunho_id, operador_id) values (rasc, uid);
    update mensageria_interna.whatsapp_regras_evento set modelo_rascunho_id = rasc, meta_template_id = '1234567890', meta_nome = lower(e), meta_idioma = 'pt_BR', janela_inicio = '09:00', janela_fim = '11:00',
      meta_corpo = case when e = 'COBRANCA_DIVIDA_DIARIA' then 'Olá, {{1}}! Aqui é da Kaza Pet. Identificamos {{2}} pendência(s) em aberto, no total de {{3}}, a mais antiga com vencimento em {{4}}.'
                        when e = 'COBRANCA_RESPOSTA_RECEBIDA' then 'Olá, {{1}}! Recebemos sua resposta sobre a cobrança.'
                        else 'Olá, {{1}}! O pagamento de {{2}} vence em {{3}}.' end,
      tags_parametros = case when e = 'COBRANCA_DIVIDA_DIARIA' then array['NOME_CLIENTE','QTD_PENDENCIAS','VALOR_TOTAL','DATA_VENCIMENTO_MAIS_ANTIGO']
                             when e = 'COBRANCA_RESPOSTA_RECEBIDA' then array['NOME_CLIENTE'] else array['NOME_CLIENTE','VALOR_PACOTE','DATA_VENCIMENTO'] end,
      meta_botoes = case when e = 'COBRANCA_DIVIDA_DIARIA' then array['Desconheço esta cobrança','Falar com a equipe'] else null end
     where empresa_id = z.empresa_id and unidade_id = z.unidade_id and evento_codigo = e;
  end loop;
  end loop;
  v := v || case when jsonb_array_length(public.financeiro_cobranca_painel()->'checklist') = 5 and (select bool_and((y->>'pronto')::boolean) from jsonb_array_elements(public.financeiro_cobranca_painel()->'checklist') y) then 'OK ' else 'FALHA ' end || 'checklist_tudo_pronto_com_piloto_desligado; ';
  perform public.financeiro_piloto_definir(u, true);
  r := public.financeiro_cobranca_geral_definir(u, true);
  v := v || case when r->>'codigo' = 'PRE_REQUISITO' and r->>'mensagem' like '%cliente liberado%' then 'OK ' else 'FALHA ' || r::text || ' ' end || 'sem_cliente_liberado_nao_liga; ';
  perform public.financeiro_liberado_adicionar(u, 'CLI-990001');
  r := public.financeiro_cobranca_regra_definir(u, 'COBRANCA_DIVIDA_DIARIA', true);
  v := v || case when r->>'status' = 'ok' and (select bool_and(lote_ativo_desde is not null) from mensageria_interna.whatsapp_regras_evento where evento_codigo = 'COBRANCA_DIVIDA_DIARIA') then 'OK ' else 'FALHA ' || r::text || ' ' end || 'regra_liga_com_modelo_vinculado; ';
  r := public.financeiro_cobranca_geral_definir(u, true);
  v := v || case when r->>'status' = 'ok' and public.financeiro_cobranca_geral() then 'OK ' else 'FALHA ' || r::text || ' ' end || 'geral_liga_com_tudo_pronto; ';
  v := v || case when exists (select 1 from public.financeiro_auditoria where acao = 'cobranca_geral') and exists (select 1 from public.financeiro_auditoria where acao = 'cobranca_regra') then 'OK ' else 'FALHA ' end || 'auditoria_registrada; ';
  -- 4) A receber: etiqueta da cobrança, lembrete, totais e bolinha
  r := public.financeiro_a_receber();
  select count(*) into n1 from jsonb_array_elements(r->'devedores') x where x->>'cliente_id' = 'CLI-990001' and x->>'cobranca' = 'ativa';
  v := v || case when n1 >= 1 and (public.financeiro_devendo_contagem()->>'quantidade')::int = jsonb_array_length(r->'devedores') then 'OK ' else 'FALHA ' || n1 || ' ' end || 'a_receber_cobranca_ativa_e_bolinha_igual; ';
  perform public.financeiro_liberado_remover(u, 'CLI-990001');
  select count(*) into n1 from jsonb_array_elements(public.financeiro_a_receber()->'devedores') x where x->>'cliente_id' = 'CLI-990001' and x->>'cobranca' = 'fora_do_piloto';
  v := v || case when n1 >= 1 then 'OK ' else 'FALHA ' end || 'a_receber_fora_do_piloto; ';
  perform public.financeiro_liberado_adicionar(u, 'CLI-990001');
  insert into public.financeiro_pausas_cobranca(aviso_id, cliente_id, ciclo_id, origem) values (null, 'CLI-990001', cic, 'quer_falar_equipe');
  select count(*) into n1 from jsonb_array_elements(public.financeiro_a_receber()->'devedores') x where x->>'ciclo_id' = cic::text and x->>'cobranca' = 'pausada';
  v := v || case when n1 = 1 then 'OK ' else 'FALHA ' end || 'a_receber_pausada; ';
  perform public.financeiro_cobranca_geral_definir(u, false);
  perform public.financeiro_piloto_definir(u, false);
  delete from public.financeiro_pausas_cobranca where ciclo_id = cic;
  select count(*) into n1 from jsonb_array_elements(public.financeiro_a_receber()->'devedores') x where x->>'ciclo_id' = cic::text and x->>'cobranca' = 'desligada';
  v := v || case when n1 = 1 then 'OK ' else 'FALHA ' end || 'a_receber_desligada_com_geral_off; ';
  select c.id into cic2 from public.contrato_ciclos c join public.contratos ct on ct.id = c.contrato_id
    where ct.cliente_id = 'CLI-990001' and c.situacao_financeira = 'pendente' and ct.status = 'ativo' and c.estado <> 'cancelado' and c.id <> cic order by c.id limit 1;
  if cic2 is not null then
    update public.contrato_ciclos set data_ancora_pretendida = date '2026-12-14' + ((dia_semana_pretendido - extract(dow from date '2026-12-14')::int + 7) % 7) where id = cic2 returning data_ancora_pretendida into dv;
    select (x->>'lembrete_data')::date into ld from (select x from jsonb_array_elements(public.financeiro_a_receber()->'aVencer') x where x->>'ciclo_id' = cic2::text) q;
  end if;
  v := v || case when cic2 is null then 'OK(sem 2o ciclo) ' when ld = public.financeiro_dia_util_anterior(dv - 2) then 'OK ' else 'FALHA ' || ld::text || ' ' end || 'lembrete_2_dias_antes_ajustado_dia_util; ';
  -- 5) histórico, perdoadas e série do DRE
  insert into mensageria_interna.whatsapp_outbox_eventos(empresa_id, unidade_id, evento_codigo, ocorrencia, ocorrido_em, disponivel_em, snapshot, estado)
    values (emp, uni, 'COBRANCA_DIVIDA_DIARIA', 'ensaio:hist:1', now(), now(), jsonb_build_object('cliente_id', 'CLI-990001'), 'lida'),
           (emp, uni, 'COBRANCA_PACOTE_LEMBRETE', 'ensaio:hist:2', now(), now(), jsonb_build_object('cliente_id', 'CLI-990001'), 'falhou');
  v := v || case when jsonb_array_length(public.financeiro_cobranca_historico(7, 'lida')->'itens') = 1 and jsonb_array_length(public.financeiro_cobranca_historico(7, 'falhou')->'itens') = 1
       and jsonb_array_length(public.financeiro_cobranca_historico(7, null)->'itens') >= 2 then 'OK ' else 'FALHA ' end || 'historico_filtra_por_resultado; ';
  v := v || case when public.financeiro_perdoadas()->>'status' = 'ok' then 'OK ' else 'FALHA ' end || 'perdoadas_le; ';
  r := public.financeiro_dre_serie('2026-12-12');
  v := v || case when jsonb_array_length(r->'meses') = 6 and (r->'meses'->5->>'inicio') = '2026-12-01' and (r->'meses'->0->>'inicio') = '2026-07-01'
       and (r->'meses'->5->>'resultado')::numeric = (public.financeiro_dre_periodo('2026-12-01', '2026-12-31')->>'resultado')::numeric then 'OK ' else 'FALHA ' || r::text || ' ' end || 'dre_serie_6_meses; ';
  raise exception using message = 'ENSAIO REDESENHO: ' || v;
end $t$;
