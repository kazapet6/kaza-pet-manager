begin;

-- O executor deve habilitar a sessão local explicitamente antes de iniciar este arquivo.

do $teste$
declare
  emp uuid := gen_random_uuid(); uni uuid := gen_random_uuid(); op uuid := gen_random_uuid();
  grupo uuid; atendimento uuid; servico uuid; cliente text; pet text; destino uuid;
  modelo uuid; versao uuid; versao_obg uuid; regra uuid; evento uuid; mensagem uuid;
  inicio timestamptz := (((clock_timestamp() at time zone 'America/Sao_Paulo')::date + 3) + time '14:00') at time zone 'America/Sao_Paulo';
  convite jsonb; botoes jsonb; resposta jsonb; obrigado jsonb; cfg jsonb;
  token text; inbound text; resultado jsonb; reserva_cobranca uuid;
  phone text := '5511000000000'; waba text := '123456'; sender text := '654321';
begin
  if inet_server_addr() is not null or current_setting('kaza.whatsapp_ensaio_isolado',true) is distinct from 'true' then
    raise exception 'FIXTURE_EXIGE_BANCO_LOCAL_ISOLADO';
  end if;
  insert into auth.users(id,email,raw_app_meta_data) values(op,'backup-fixture@example.invalid',
    jsonb_build_object('role','internal','whatsapp_admin',true));
  perform set_config('request.jwt.claims',jsonb_build_object('sub',op,'role','authenticated',
    'app_metadata',jsonb_build_object('role','internal','whatsapp_admin',true))::text,true);
  insert into mensageria_interna.empresas(id,nome) values(emp,'Empresa de teste');
  insert into mensageria_interna.unidades(empresa_id,unidade_id,nome,confirmacao_ativa) values(emp,uni,'Unidade de teste',true);
  insert into mensageria_interna.acessos_unidades(usuario_id,empresa_id,unidade_id) values(op,emp,uni);
  insert into public.clientes(nome,whatsapp) values('Tutor de teste',phone) returning id into cliente;
  insert into public.pets(cliente_id,nome,especie,porte,pelagem,temperamento)
    values(cliente,'Pet de teste','cao','pequeno','curta','calmo') returning id into pet;
  insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id) values(cliente,emp,uni);
  insert into public.mensageria_destinatarios(cliente_id,telefone,ativo,consentimento)
    values(cliente,phone,true,true) returning id into destino;
  insert into public.servicos(nome,preco_base) values('Serviço sintético recuperação',100) returning id into servico;
  insert into public.grupos_agendamento(cliente_id,data_operacional,horario_chegada_comprometido)
    values(cliente,(inicio at time zone 'America/Sao_Paulo')::date,inicio) returning id into grupo;
  insert into public.atendimentos(pet_id,servico_id,grupo_agendamento_id,status,inicio_planejado,horario_chegada_comprometido,
    inicio_operacional_planejado,conclusao_operacional_prevista,retirada_prevista,valor_calculado,valor_final)
    values(pet,servico,grupo,'agendado',inicio,inicio,inicio,inicio+interval '1 hour',inicio+interval '1 hour',100,100)
    returning id into atendimento;
  insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel)
    values('AGENDAMENTO_CONFIRMADO_WHATSAPP','Agradecimento','agenda','definido',true) on conflict do nothing;
  insert into public.mensageria_modelos(codigo,nome,contexto,ativo) values('RESTORE_FIXTURE','Modelo sintético','agenda',true)
    returning id into modelo;
  insert into public.mensageria_modelo_versoes(modelo_id,numero,estado,texto,criado_por)
    values(modelo,1,'publicada','Obrigado, {{NOME_TUTOR}}. {{NOME_PET}} — {{NOME_EMPRESA}}!',op) returning id into versao;
  insert into public.mensageria_regras(evento_codigo,modelo_versao_id,nome,ativo)
    values('NOVO_AGENDAMENTO',versao,'Convite sintético recuperação',true) returning id into regra;
  insert into public.mensageria_regras(evento_codigo,modelo_versao_id,nome,ativo)
    values('AGENDAMENTO_CONFIRMADO_WHATSAPP',versao,'Agradecimento sintético recuperação',true);
  insert into public.mensageria_eventos(evento_codigo,chave_ocorrencia,cliente_id,pet_id,atendimento_id,empresa_id,unidade_id)
    values('NOVO_AGENDAMENTO','restore:'||atendimento,cliente,pet,atendimento,emp,uni) returning id into evento;
  insert into public.mensageria_mensagens(evento_id,regra_id,destinatario_id,modelo_versao_id,chave_comunicacao,status)
    values(evento,regra,destino,versao,'restore:'||atendimento,'pendente') returning id into mensagem;
  if not public.mensageria_preparar_convite_producao(emp,uni,waba,sender,phone) then raise exception 'FIXTURE_CONVITE'; end if;
  convite := public.mensageria_reservar_whatsapp_producao(emp,uni,waba,sender,phone);
  if convite is null then raise exception 'FIXTURE_RESERVA'; end if;
  if public.mensageria_reservar_whatsapp_producao(emp,uni,waba,sender,phone) is not null then raise exception 'FIXTURE_DUPLICATA'; end if;
  botoes := public.mensageria_tokens_convite_producao(emp,uni,(convite->>'reserva')::uuid);
  token := botoes->>'confirmar';
  if token is null then raise exception 'FIXTURE_TOKEN'; end if;
  if not public.mensageria_finalizar_whatsapp_producao(emp,uni,(convite->>'reserva')::uuid,'aceita','wamid.simulado_convite') then
    raise exception 'FIXTURE_ACEITE'; end if;
  for n in 1..2 loop
    inbound := 'wamid.simulado_clique_'||n;
    resposta := jsonb_build_object('object','whatsapp_business_account','entry',jsonb_build_array(jsonb_build_object(
      'id',waba,'changes',jsonb_build_array(jsonb_build_object('field','messages','value',jsonb_build_object(
        'metadata',jsonb_build_object('phone_number_id',sender),'messages',jsonb_build_array(jsonb_build_object(
          'id',inbound,'from',phone,'type','button','context',jsonb_build_object('id','wamid.simulado_convite'),
          'button',jsonb_build_object('payload',token)))))))));
    perform public.mensageria_persistir_webhook_meta(encode(sha256(convert_to(inbound,'UTF8')),'hex'),resposta,'processavel',
      jsonb_build_array(jsonb_build_object('dedupe_key',inbound,'tipo','mensagem_inbound','tipo_mensagem','button',
        'mensagem_externa_id',inbound,'ocorrido_at',clock_timestamp())));
  end loop;
  if public.mensageria_processar_cliques_producao(emp,uni,waba,sender,op)<>2 then raise exception 'FIXTURE_CONSUMO'; end if;
  if (select status from public.atendimentos where id=atendimento) is distinct from 'confirmado' then
    raise exception 'FIXTURE_STATUS'; end if;
  if (select count(*) from public.mensageria_mensagens m join public.mensageria_eventos e on e.id=m.evento_id
    where e.empresa_id=emp and m.whatsapp_envio->>'kind'='agradecimento')<>1 then raise exception 'FIXTURE_AGRADECIMENTO_UNICO'; end if;
  obrigado := public.mensageria_reservar_whatsapp_producao(emp,uni,waba,sender,phone);
  if obrigado->'envio'->>'texto' is distinct from 'Obrigado, Tutor de teste. Pet de teste — Empresa de teste!' then
    raise exception 'FIXTURE_AGRADECIMENTO_RENDERIZADO'; end if;
  perform public.mensageria_finalizar_whatsapp_producao(emp,uni,(obrigado->>'reserva')::uuid,'aceita','wamid.simulado_obrigado');
  inicio := clock_timestamp()-interval '3 days';
  insert into public.grupos_agendamento(cliente_id,data_operacional,horario_chegada_comprometido)
    values(cliente,(inicio at time zone 'America/Sao_Paulo')::date,inicio) returning id into grupo;
  insert into public.atendimentos(pet_id,servico_id,grupo_agendamento_id,status,inicio_planejado,horario_chegada_comprometido,
    inicio_operacional_planejado,conclusao_operacional_prevista,retirada_prevista,valor_calculado,valor_final)
    values(pet,servico,grupo,'concluido',inicio,inicio,inicio,inicio+interval '1 hour',inicio+interval '1 hour',100,100)
    returning id into atendimento;
  resultado := public.registrar_recebimento_atendimento_056(jsonb_build_object('atendimentoId',atendimento,
    'usuarioId',op,'valor',40,'formaPagamento','pix','chaveIdempotencia',gen_random_uuid(),
    'dataEfetiva',(clock_timestamp() at time zone 'America/Sao_Paulo')::date));
  if resultado->>'status' is distinct from 'registrado' then raise exception 'FIXTURE_RECEBIMENTO_PARCIAL: %',resultado->>'codigo'; end if;
  cfg := jsonb_build_object('ativo',true,'revisao',0,'atraso_dias',1,'intervalo_dias',7,'inicio','00:00','fim','23:59:59',
    'template','kaza_aviso_fixture','rascunho','Olá {{NOME_TUTOR}}, {{NOME_PET}}: {{VALOR_EM_ABERTO}} — {{NOME_EMPRESA}}');
  perform public.mensageria_central_producao(emp,uni,'salvar_cobranca',cfg);
  perform public.mensageria_central_producao(emp,uni,'publicar_cobranca','{"revisao":1}');
  perform public.mensageria_central_producao(emp,uni,'salvar_cobranca',cfg||'{"revisao":2}');
  if public.mensageria_enfileirar_cobranca_producao(emp,uni,waba,sender,phone)<>1 then raise exception 'FIXTURE_FILA_COBRANCA'; end if;
  if public.mensageria_enfileirar_cobranca_producao(emp,uni,waba,sender,phone)<>0 then raise exception 'FIXTURE_DUPLICATA_COBRANCA'; end if;
  convite := public.mensageria_reservar_whatsapp_producao(emp,uni,waba,sender,phone);
  reserva_cobranca := (convite->>'reserva')::uuid;
  if reserva_cobranca is null then raise exception 'FIXTURE_RESERVA_COBRANCA'; end if;
  resultado := public.mensageria_revalidar_cobranca_producao(emp,uni,reserva_cobranca);
  if resultado->'variaveis'->>'VALOR_EM_ABERTO' is distinct from 'R$ 60,00' then raise exception 'FIXTURE_SALDO_60'; end if;
  resultado := public.registrar_recebimento_atendimento_056(jsonb_build_object('atendimentoId',atendimento,
    'usuarioId',op,'valor',60,'formaPagamento','pix','chaveIdempotencia',gen_random_uuid(),
    'dataEfetiva',(clock_timestamp() at time zone 'America/Sao_Paulo')::date));
  if resultado->>'status' is distinct from 'registrado' then raise exception 'FIXTURE_QUITACAO: %',resultado->>'codigo'; end if;
  if public.mensageria_revalidar_cobranca_producao(emp,uni,reserva_cobranca) is not null then
    raise exception 'FIXTURE_SUPRESSAO'; end if;
  if not public.mensageria_cancelar_cobranca_producao(emp,uni,reserva_cobranca) then raise exception 'FIXTURE_CANCELAMENTO_COBRANCA'; end if;
  raise warning 'RESTORE_V3_SALDO_PARCIAL_QUITACAO_E_SUPRESSAO_PASS';
  raise warning 'RESTORE_V3_STATUS_E_AGRADECIMENTO_PASS';
end
$teste$;

rollback;
