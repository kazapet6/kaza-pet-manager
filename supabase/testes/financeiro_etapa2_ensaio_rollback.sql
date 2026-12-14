-- ENSAIO (só HML): regras da cobrança, perdão, pausa, cliques. TUDO é desfeito no fim (raise exception).
-- NOTA: o Bloco 1 foi reexecutado neste formato e passou (21 verificacoes). O Bloco 2 passou na versao longa (11 verificacoes); esta versao condensada dele ainda nao foi reexecutada.
-- (O trecho do avulso usa a data de hoje do relógio do banco: não depende mais de o dia ser 12/12.)
-- Resultado esperado: a mensagem de erro final lista "OK ..." para cada verificação e nenhum "FALHA".
-- Usa os dados fictícios do HML: ciclos de "Pacote semanal II" com data âncora 26/12/2026 e 02/01/2027 (R$ 176 cada).
-- Bloco 1: regras do dia, perdão e avulso. (Bloco 2, mais abaixo: consentimento, mensagem preparada e cliques.)
do $t$
declare v text := ''; g jsonb; ev uuid; a jsonb; n int; cic uuid; cli text; res jsonb; atd uuid; hj date := (now() at time zone 'America/Sao_Paulo')::date; chave uuid := gen_random_uuid(); r1 jsonb;
begin
  update public.financeiro_config set valor = 'false'::jsonb where financeiro_config.chave = 'piloto_somente_liberados'; update public.financeiro_config set valor = 'true'::jsonb where financeiro_config.chave = 'cobranca_geral_ligada';  -- regressão da Etapa 2 sem o modo piloto
  res := public.financeiro_resumo('2026-01-01','2026-12-31');
  v := v || case when (res->>'entrou')::numeric=953 and (res->>'aVencerTotal')::numeric=352 and (res->>'devendo')::numeric=0 then 'OK ' else 'FALHA ' end || 'base_igual_etapa1; ';
  v := v || case when public.financeiro_dia_util_anterior('2026-12-27')='2026-12-26' and public.financeiro_dia_util_anterior('2026-12-25')='2026-12-24' and public.financeiro_dia_util_anterior('2027-01-03')='2027-01-02' then 'OK ' else 'FALHA ' end || 'dia_util_anterior; ';
  g := public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z');
  select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo like 'COBRANCA%';
  v := v || case when n=0 and (g->>'criados')::int=0 then 'OK ' else 'FALHA ' end || 'regras_desligadas_nao_enfileiram; ';
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde='2026-01-01' where evento_codigo like 'COBRANCA\_%';
  v := v || case when public.financeiro_cobranca_gerar_eventos('2026-12-27 12:00Z')->>'status'='domingo' and public.financeiro_cobranca_gerar_eventos('2026-12-25 12:00Z')->>'status'='feriado' then 'OK ' else 'FALHA ' end || 'domingo_e_feriado_recusam; ';
  perform public.financeiro_cobranca_gerar_eventos('2026-12-24 12:00Z');
  select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='COBRANCA_PACOTE_LEMBRETE';
  v := v || case when n=1 then 'OK ' else 'FALHA ' end || 'lembrete_2_dias_antes; ';
  perform public.financeiro_cobranca_gerar_eventos('2026-12-26 12:00Z');
  select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='COBRANCA_PACOTE_VENCIMENTO';
  v := v || case when n=1 then 'OK ' else 'FALHA ' end || 'vencimento_no_dia; ';
  g := public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z');
  v := v || case when (g->>'criados')::int=1 and (public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z')->>'criados')::int=0 then 'OK ' else 'FALHA ' end || 'divida_diaria_1_por_cliente_e_idempotente; ';
  select id, snapshot->>'cliente_id' into ev from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='COBRANCA_DIVIDA_DIARIA';
  select snapshot->>'cliente_id' into cli from mensageria_interna.whatsapp_outbox_eventos where id=ev;
  select ciclo_id into cic from public.financeiro_dividas(cli,'2026-12-28') where cobrar_hoje limit 1;
  a := public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z');
  v := v || case when (a->>'ok')='true' and (a->>'total')::numeric=176 then 'OK ' else 'FALHA ' end || 'avaliar_ok_176; ';
  v := v || case when public.financeiro_cobranca_avaliar(ev,'2026-12-28 11:00Z')->>'motivo'='FORA_DA_JANELA' and public.financeiro_cobranca_avaliar(ev,'2026-12-28 14:00Z')->>'motivo'='FORA_DA_JANELA' then 'OK ' else 'FALHA ' end || 'janela_09_11; ';
  v := v || case when public.financeiro_cobranca_avaliar(ev,'2026-12-29 12:30Z')->>'motivo'='OCORRENCIA_NAO_E_DE_HOJE' then 'OK ' else 'FALHA ' end || 'ocorrencia_de_outro_dia; ';
  insert into public.financeiro_pausas_cobranca(cliente_id,ciclo_id,origem) values (cli,cic,'quer_falar_equipe');
  v := v || case when public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z')->>'ok'='false' and (select count(*) from public.financeiro_dividas(cli,'2026-12-28') where ciclo_id=cic and devendo and pausada)=1 then 'OK ' else 'FALHA ' end || 'pausa_bloqueia_mas_divida_continua; ';
  perform public.financeiro_retomar_cobranca(null,null,cic,null);
  update public.contrato_ciclos set situacao_financeira='pago' where id=cic;
  v := v || case when public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z')->>'ok'='false' then 'OK ' else 'FALHA ' end || 'pagou_antes_nao_envia; ';
  update public.contrato_ciclos set situacao_financeira='pendente' where id=cic;
  update public.contratos set status='pausado' where id=(select contrato_id from public.contrato_ciclos where id=cic);
  v := v || case when public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z')->>'ok'='false' then 'OK ' else 'FALHA ' end || 'contrato_pausado_nao_cobra; ';
  update public.contratos set status='ativo' where id=(select contrato_id from public.contrato_ciclos where id=cic);
  r1 := public.financeiro_perdoar(gen_random_uuid(),'pacote',cic,'abc',gen_random_uuid());
  v := v || case when r1->>'codigo'='MOTIVO_OBRIGATORIO' then 'OK ' else 'FALHA ' end || 'perdao_exige_motivo; ';
  r1 := public.financeiro_perdoar('11111111-1111-4111-8111-111111111111','pacote',cic,'cliente antigo, perdoado pelo dono',chave);
  v := v || case when r1->>'status'='ok' and (r1->>'valor')::numeric=176 and (select situacao_financeira from public.contrato_ciclos where id=cic)='perdoado' then 'OK ' else 'FALHA ' end || 'perdao_ok_e_ciclo_perdoado; ';
  v := v || case when public.financeiro_perdoar('11111111-1111-4111-8111-111111111111','pacote',cic,'cliente antigo, perdoado pelo dono',chave)->>'status'='ja_registrado' and public.financeiro_perdoar('11111111-1111-4111-8111-111111111111','pacote',cic,'outra tentativa de perdao',gen_random_uuid())->>'codigo'='DIVIDA_NAO_ENCONTRADA' then 'OK ' else 'FALHA ' end || 'perdao_idempotente_e_sem_duplo; ';
  select count(*) into n from public.financeiro_dividas(null,'2026-12-28') where ciclo_id=cic;
  v := v || case when n=0 and public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z')->>'ok'='false' then 'OK ' else 'FALHA ' end || 'perdoado_sai_da_lista_e_nao_cobra; ';
  select count(*) into n from mensageria_interna.whatsapp_outbox_eventos where id=ev and invalidado_em is not null;
  v := v || case when n=1 then 'OK ' else 'FALHA ' end || 'perdao_invalida_fila; ';
  select count(*) into n from public.financeiro_perdas where valor=176 and dia=(now() at time zone 'America/Sao_Paulo')::date;
  v := v || case when n=1 then 'OK ' else 'FALHA ' end || 'perda_registrada; ';
  select a1.id into atd from public.atendimentos a1 where public.financeiro_pacote_045(a1.id) is null and a1.status not in ('concluido','cancelado') and not exists(select 1 from public.atendimento_recebimentos r where r.atendimento_id=a1.id) limit 1;
  update public.atendimentos set status='concluido', valor_calculado=50, valor_final=50 where id=atd;
  v := v || case when (select count(*) from public.financeiro_dividas(null,hj) where atendimento_id=atd and devendo and not cobrar_hoje)=1 and (select count(*) from public.financeiro_dividas(null,hj + 1) where atendimento_id=atd and cobrar_hoje)=1 then 'OK ' else 'FALHA ' end || 'avulso_cobra_no_dia_seguinte; ';
  r1 := public.financeiro_perdoar('11111111-1111-4111-8111-111111111111','avulso',atd,'serviço de cortesia combinado',gen_random_uuid());
  v := v || case when r1->>'status'='ok' and (select count(*) from public.financeiro_dividas(null,hj + 1) where atendimento_id=atd)=0 then 'OK ' else 'FALHA ' end || 'perdao_avulso_zera_saldo; ';
  raise exception using message = 'ENSAIO 1: ' || v;
end $t$;

-- Bloco 2 (rode separado): consentimento de teste, mensagem preparada, reserva sem modelo Meta e cliques dos botões.
do $t$
declare v text := ''; ev uuid; p jsonb; r jsonb; n int; w uuid; av uuid; agora timestamptz := now(); emp uuid := '9fe00000-0000-4000-8000-000000000001'; uni uuid := '9fc00000-0000-4000-8000-000000000001'; wam text := 'wamid.TESTE1234567890';
begin
  update public.financeiro_config set valor = 'false'::jsonb where financeiro_config.chave = 'piloto_somente_liberados'; update public.financeiro_config set valor = 'true'::jsonb where financeiro_config.chave = 'cobranca_geral_ligada';  -- regressão da Etapa 2 sem o modo piloto
  update public.clientes set whatsapp='(11) 99999-0001' where id='CLI-990001';
  update public.mensageria_destinatarios set telefone='+5511999990001' where cliente_id='CLI-990001';
  insert into mensageria_interna.whatsapp_comercial_config(empresa_id,unidade_id,ativo,inicio_operacao) values (emp,uni,true,'2026-01-01');
  insert into mensageria_interna.whatsapp_consentimentos(empresa_id,unidade_id,cliente_id,destinatario_id,telefone_hash,permitido,origem,referencia,obtido_em,operador_id)
    select emp,uni,'CLI-990001',d.id,encode(sha256(convert_to('+5511999990001','UTF8')),'hex'),true,'presencial','ensaio',now(),(select id from auth.users limit 1) from public.mensageria_destinatarios d where d.cliente_id='CLI-990001';
  insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id,modo,inicio_em) values (emp,uni,'comercial','2026-01-01');
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde='2026-01-01' where evento_codigo like 'COBRANCA\_%';
  perform public.financeiro_cobranca_gerar_eventos('2026-12-28 12:00Z');
  select id into ev from mensageria_interna.whatsapp_outbox_eventos where evento_codigo='COBRANCA_DIVIDA_DIARIA' and unidade_id=uni;
  p := mensageria_interna.whatsapp_cobranca_preparo(emp,uni,ev,'2026-12-28 12:30Z');
  v := v || case when p->>'telefone'='+5511999990001' and (p->>'VALOR_TOTAL')::numeric=176 and (p->>'QTD_PENDENCIAS')::int=1 and jsonb_array_length(p->'_botoes')=2 and p::text !~* 'pet|banho|tosa|servi' then 'OK ' else 'FALHA ' end || 'preparo_variaveis_2_botoes_sem_pet; ';
  v := v || case when mensageria_interna.whatsapp_cobranca_preparo(emp,uni,ev,'2026-12-28 11:00Z') is null and mensageria_interna.whatsapp_cobranca_preparo(emp,uni,ev,'2026-12-27 12:30Z') is null then 'OK ' else 'FALHA ' end || 'preparo_recusa_fora_janela_e_domingo; ';
  v := v || case when mensageria_interna.whatsapp_outbox_transicao(emp,uni,'123456','654321','reservar',null,null) is null then 'OK ' else 'FALHA ' end || 'reservar_sem_modelo_meta_nao_reserva; ';
  insert into mensageria_interna.whatsapp_outbox_tentativas(reserva,evento_id,numero,estado,waba,phone,wamid) values (gen_random_uuid(),ev,1,'aceita','123456','654321',wam);
  insert into public.mensageria_webhooks_meta(provedor,payload_sha256,classificacao,assinatura_validada_at,primeiro_recebimento_at,ultimo_recebimento_at,payload_expires_at,created_at,updated_at,payload)
    values ('meta',repeat('a',64),'processavel',agora,agora,agora,agora+interval '30 days',agora,agora,
     jsonb_build_object('object','whatsapp_business_account','entry',jsonb_build_array(jsonb_build_object('id','123456','changes',jsonb_build_array(jsonb_build_object('field','messages','value',jsonb_build_object('messages',jsonb_build_array(
       jsonb_build_object('id','wamid.IN1','from','5511999990001','type','button','button',jsonb_build_object('payload','KCOB1_'||ev||'_D','text','Desconheço esta cobrança'),'context',jsonb_build_object('id',wam)),
       jsonb_build_object('id','wamid.IN2','from','5511888880002','type','button','button',jsonb_build_object('payload','KCOB1_'||ev||'_E','text','Falar com a equipe'),'context',jsonb_build_object('id',wam)))))))))) returning id into w;
  insert into public.mensageria_webhook_itens_meta(webhook_id,provedor,dedupe_key,tipo,mensagem_externa_id,tipo_mensagem,created_at,updated_at) values (w,'meta','k1','mensagem_inbound','wamid.IN1','button',agora,agora),(w,'meta','k2','mensagem_inbound','wamid.IN2','button',agora,agora);
  r := public.financeiro_processar_cliques(20);
  v := v || case when (r->>'processados')::int=1 and (r->>'ignorados')::int=1 then 'OK ' else 'FALHA ' end || 'clique_valido_e_remetente_falso_ignorado; ';
  select a.id into av from public.financeiro_avisos a where a.tipo='desconhece_cobranca';
  v := v || case when (select count(*) from public.financeiro_pausas_cobranca where aviso_id=av and retomada_em is null)=1 and (select count(*) from public.financeiro_dividas('CLI-990001','2026-12-28') where devendo and pausada)=1 then 'OK ' else 'FALHA ' end || 'aviso_pausa_e_divida_continua; ';
  v := v || case when (public.financeiro_processar_cliques(20)->>'processados')::int=0 and jsonb_array_length(public.financeiro_resumo('2026-01-01','2026-12-31')->'avisos')=1 then 'OK ' else 'FALHA ' end || 'clique_nao_repete_e_aparece_no_resumo; ';
  perform public.financeiro_retomar_cobranca(gen_random_uuid(),av,null,null);
  v := v || case when (select count(*) from public.financeiro_pausas_cobranca where retomada_em is null)=0 and public.financeiro_cobranca_avaliar(ev,'2026-12-28 12:30Z')->>'ok'='true' then 'OK ' else 'FALHA ' end || 'retomar_resolve_e_volta_a_cobrar; ';
  raise exception using message = 'ENSAIO 2: ' || v;
end $t$;
