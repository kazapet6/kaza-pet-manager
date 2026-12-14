-- ENSAIO Etapa 2b (só HML): Carnaval/Corpus Christi, modo piloto, resposta automática ao clique, ciclo renovado após perdão.
-- TUDO é desfeito no fim (raise exception). Resultado: a mensagem de erro lista "OK ..." por verificação; qualquer "FALHA" = problema.
do $t$
declare v text := ''; u uuid := '11111111-1111-4111-8111-111111111111'; ev uuid; a jsonb; p jsonb; r jsonb; w uuid; av uuid; av2 uuid; n int; res jsonb;
  emp uuid := '9fe00000-0000-4000-8000-000000000001'; uni uuid := '9fc00000-0000-4000-8000-000000000001'; wam text := 'wamid.TESTE2B0001'; agora timestamptz := now();
  cic uuid; cli text; ev_resp uuid; novo uuid; old public.contrato_ciclos;
begin
  update public.financeiro_config set valor = 'true'::jsonb where financeiro_config.chave = 'cobranca_geral_ligada';  -- chave geral (nasce desligada)
  -- 1) Feriados
  v := v || case when (select count(*) from public.financeiro_feriados where (nome like 'Carnaval%' and extract(dow from data) in (1,2)) or (nome = 'Corpus Christi' and extract(dow from data) = 4)) = 6
       and not public.financeiro_eh_dia_de_cobranca('2026-02-17') and not public.financeiro_eh_dia_de_cobranca('2027-05-27') and public.financeiro_eh_dia_de_cobranca('2026-02-18')
       and public.financeiro_dia_util_anterior('2026-02-17') = '2026-02-14' and (select count(*) from public.financeiro_feriados) = 26 then 'OK ' else 'FALHA ' end || 'carnaval_corpus_christi_2026_2027; ';
  -- 2) Piloto: ligado por padrão, lista vazia = ninguém recebe
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde = '2026-01-01' where evento_codigo like 'COBRANCA\_%';
  v := v || case when public.financeiro_piloto_ligado() and jsonb_array_length(public.financeiro_cobranca_previa('2026-12-28')->'clientes') = 0
       and (public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z')->>'criados')::int = 0 then 'OK ' else 'FALHA ' end || 'piloto_ligado_lista_vazia_ninguem_recebe; ';
  perform public.financeiro_liberado_adicionar(u, 'CLI-990001');
  v := v || case when jsonb_array_length(public.financeiro_cobranca_previa('2026-12-28')->'clientes') = 1 and (public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z')->>'criados')::int = 1 then 'OK ' else 'FALHA ' end || 'cliente_liberado_recebe; ';
  select id into ev from mensageria_interna.whatsapp_outbox_eventos where evento_codigo = 'COBRANCA_DIVIDA_DIARIA';
  v := v || case when public.financeiro_cobranca_avaliar(ev, '2026-12-28 12:30Z')->>'ok' = 'true' then 'OK ' else 'FALHA ' end || 'avaliar_ok_liberado; ';
  perform public.financeiro_liberado_remover(u, 'CLI-990001');
  v := v || case when public.financeiro_cobranca_avaliar(ev, '2026-12-28 12:30Z')->>'motivo' = 'FORA_DO_PILOTO' then 'OK ' else 'FALHA ' end || 'removido_da_lista_nao_envia_mais; ';
  perform public.financeiro_piloto_definir(u, false);
  v := v || case when public.financeiro_cobranca_avaliar(ev, '2026-12-28 12:30Z')->>'ok' = 'true' and not public.financeiro_piloto_ligado() then 'OK ' else 'FALHA ' end || 'piloto_desligado_todos; ';
  perform public.financeiro_piloto_definir(u, true);
  perform public.financeiro_liberado_adicionar(u, 'CLI-990001');
  v := v || case when jsonb_array_length(public.financeiro_liberados_listar()->'liberados') = 1 and public.financeiro_liberado_adicionar(u, 'nao-existe')->>'codigo' = 'CLIENTE_NAO_ENCONTRADO'
       and jsonb_array_length(public.financeiro_clientes_buscar('a')->'clientes') = 0 then 'OK ' else 'FALHA ' end || 'lista_e_busca; ';
  -- 3) Resposta automática ao clique (regra ligada)
  update public.clientes set whatsapp = '(11) 99999-0001' where id = 'CLI-990001';
  update public.mensageria_destinatarios set telefone = '+5511999990001' where cliente_id = 'CLI-990001';
  insert into mensageria_interna.whatsapp_comercial_config(empresa_id, unidade_id, ativo, inicio_operacao) values (emp, uni, true, '2026-01-01');
  insert into mensageria_interna.whatsapp_consentimentos(empresa_id, unidade_id, cliente_id, destinatario_id, telefone_hash, permitido, origem, referencia, obtido_em, operador_id)
    select emp, uni, 'CLI-990001', d.id, encode(sha256(convert_to('+5511999990001', 'UTF8')), 'hex'), true, 'presencial', 'ensaio', now() - interval '1 day', (select id from auth.users limit 1) from public.mensageria_destinatarios d where d.cliente_id = 'CLI-990001';
  update mensageria_interna.whatsapp_consentimentos set registrado_em = now() - interval '1 day' where cliente_id = 'CLI-990001';
  insert into mensageria_interna.whatsapp_outbox_config(empresa_id, unidade_id, modo, inicio_em) values (emp, uni, 'comercial', '2026-01-01');
  p := mensageria_interna.whatsapp_cobranca_preparo(emp, uni, ev, '2026-12-28 12:30Z');
  v := v || case when p->>'telefone' = '+5511999990001' and jsonb_array_length(p->'_botoes') = 2 then 'OK ' else 'FALHA ' end || 'preparo_cobranca_continua_igual; ';
  insert into mensageria_interna.whatsapp_outbox_tentativas(reserva, evento_id, numero, estado, waba, phone, wamid) values (gen_random_uuid(), ev, 1, 'aceita', '123456', '654321', wam);
  insert into public.mensageria_webhooks_meta(provedor, payload_sha256, classificacao, assinatura_validada_at, primeiro_recebimento_at, ultimo_recebimento_at, payload_expires_at, created_at, updated_at, payload)
    values ('meta', repeat('b', 64), 'processavel', agora, agora, agora, agora + interval '30 days', agora, agora,
     jsonb_build_object('object', 'whatsapp_business_account', 'entry', jsonb_build_array(jsonb_build_object('id', '123456', 'changes', jsonb_build_array(jsonb_build_object('field', 'messages', 'value', jsonb_build_object('messages', jsonb_build_array(
       jsonb_build_object('id', 'wamid.IN2B1', 'from', '5511999990001', 'type', 'button', 'button', jsonb_build_object('payload', 'KCOB1_' || ev || '_E', 'text', 'Falar com a equipe'), 'context', jsonb_build_object('id', wam)))))))))) returning id into w;
  insert into public.mensageria_webhook_itens_meta(webhook_id, provedor, dedupe_key, tipo, mensagem_externa_id, tipo_mensagem, created_at, updated_at) values (w, 'meta', 'k2b1', 'mensagem_inbound', 'wamid.IN2B1', 'button', agora, agora);
  r := public.financeiro_processar_cliques(20);
  select id into av from public.financeiro_avisos where tipo = 'quer_falar_equipe';
  select id into ev_resp from mensageria_interna.whatsapp_outbox_eventos where evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' and ocorrencia = 'cobranca:resposta:' || av;
  v := v || case when (r->>'processados')::int = 1 and ev_resp is not null then 'OK ' else 'FALHA ' end || 'clique_cria_evento_da_resposta; ';
  v := v || case when public.financeiro_cobranca_avaliar(ev_resp, '2026-12-27 06:00Z')->>'ok' = 'true' then 'OK ' else 'FALHA ' end || 'resposta_vale_o_dia_todo_ate_domingo; ';
  p := mensageria_interna.whatsapp_cobranca_preparo(emp, uni, ev_resp, '2026-12-28 03:00Z');
  v := v || case when p->>'telefone' = '+5511999990001' and p ? 'NOME_CLIENTE' and not (p ? '_botoes') and not (p ? 'VALOR_TOTAL') and not (p::text ~* 'pet|banho|tosa') then 'OK ' else 'FALHA ' || coalesce(p::text, 'nulo') || ' ' end || 'resposta_so_nome_sem_botoes_sem_valor; ';
  v := v || case when mensageria_interna.whatsapp_outbox_transicao(emp, uni, '123456', '654321', 'reservar', null, null) is null then 'OK ' else 'FALHA ' end || 'sem_modelo_meta_nada_e_reservado; ';
  v := v || case when (select a2->>'resposta_estado' from jsonb_array_elements(public.financeiro_resumo('2026-01-01', '2026-12-31')->'avisos') a2 where a2->>'id' = av::text) = 'pendente' then 'OK ' else 'FALHA ' end || 'aviso_resposta_pendente_ate_enviar; ';
  begin
    update mensageria_interna.whatsapp_outbox_eventos set estado = 'aceita' where id = ev_resp;
    v := v || case when (select a2->>'resposta_estado' from jsonb_array_elements(public.financeiro_resumo('2026-01-01', '2026-12-31')->'avisos') a2 where a2->>'id' = av::text) = 'enviada' then 'OK ' else 'FALHA ' end || 'aviso_mostra_enviada; ';
  exception when others then v := v || 'NAO_TESTADO(estado_aceita_exige_envio_real); '; end;
  update mensageria_interna.whatsapp_outbox_eventos set invalidado_em = now() where id = ev_resp;
  v := v || case when public.financeiro_cobranca_avaliar(ev_resp, '2026-12-28 12:30Z')->>'motivo' = 'INVALIDADO' then 'OK ' else 'FALHA ' end || 'resposta_invalidada_nao_envia; ';
  -- regra da resposta desligada: aviso nasce 'nao_aplicavel' e nada é enfileirado
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde = null where evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA';
  insert into public.mensageria_webhooks_meta(provedor, payload_sha256, classificacao, assinatura_validada_at, primeiro_recebimento_at, ultimo_recebimento_at, payload_expires_at, created_at, updated_at, payload)
    values ('meta', repeat('c', 64), 'processavel', agora, agora, agora, agora + interval '30 days', agora, agora,
     jsonb_build_object('object', 'whatsapp_business_account', 'entry', jsonb_build_array(jsonb_build_object('id', '123456', 'changes', jsonb_build_array(jsonb_build_object('field', 'messages', 'value', jsonb_build_object('messages', jsonb_build_array(
       jsonb_build_object('id', 'wamid.IN2B2', 'from', '5511999990001', 'type', 'button', 'button', jsonb_build_object('payload', 'KCOB1_' || ev || '_D', 'text', 'Desconheço esta cobrança'), 'context', jsonb_build_object('id', wam)))))))))) returning id into w;
  insert into public.mensageria_webhook_itens_meta(webhook_id, provedor, dedupe_key, tipo, mensagem_externa_id, tipo_mensagem, created_at, updated_at) values (w, 'meta', 'k2b2', 'mensagem_inbound', 'wamid.IN2B2', 'button', agora, agora);
  perform public.financeiro_processar_cliques(20);
  select id into av2 from public.financeiro_avisos where tipo = 'desconhece_cobranca';
  v := v || case when (select resposta_estado from public.financeiro_avisos where id = av2) = 'nao_aplicavel' and (select count(*) from mensageria_interna.whatsapp_outbox_eventos where evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA') = 1 then 'OK ' else 'FALHA ' end || 'regra_resposta_desligada_nao_enfileira; ';
  -- 4) Ciclo renovado depois do perdão nasce pendente (e o perdoado não volta)
  perform public.financeiro_piloto_definir(u, false);
  select ciclo_id into cic from public.financeiro_dividas(null, '2026-12-28') where origem = 'pacote' and not pausada limit 1;
  r := public.financeiro_perdoar(u, 'pacote', cic, 'perdao do ensaio de renovacao', gen_random_uuid());
  select * into old from public.contrato_ciclos where id = cic;
  update public.contrato_ciclos set estado = 'concluido', concluido_em = now() where id = cic;
  insert into public.contrato_ciclos(contrato_id, numero, estado, data_ancora_pretendida, dia_semana_pretendido, horario_pretendido, modalidade_transporte_pretendida, taxidog_ciclo_id_pretendido, criado_por)
    select contrato_id, numero + 100, 'reservado', '2027-01-09', dia_semana_pretendido, horario_pretendido, modalidade_transporte_pretendida, taxidog_ciclo_id_pretendido, criado_por from public.contrato_ciclos where id = cic returning id into novo;
  v := v || case when r->>'status' = 'ok' and (select situacao_financeira from public.contrato_ciclos where id = cic) = 'perdoado'
       and (select situacao_financeira from public.contrato_ciclos where id = novo) = 'pendente'
       and exists (select 1 from public.financeiro_dividas(null, '2027-01-12') d where d.ciclo_id = novo and d.cobrar_hoje)
       and not exists (select 1 from public.financeiro_dividas(null, '2027-01-12') d where d.ciclo_id = cic) then 'OK ' else 'FALHA ' end || 'ciclo_novo_apos_perdao_nasce_pendente_e_perdoado_nao_volta; ';
  v := v || case when (select prosrc from pg_proc where proname = 'renovar_ciclo_contrato') ~ 'values\(v_contrato\.id,v_numero,case when v_disponivel then ''reservado'' else ''requer_revisao'' end,''pendente''' then 'OK ' else 'FALHA ' end || 'renovacao_real_insere_sempre_pendente; ';
  raise exception using message = 'ENSAIO 2B: ' || v;
end $t$;
