begin;

create function pg_temp.materializar_ensaio(p_ciclo uuid,p_operador uuid,p_cliente text,p_pet text,
 p_servico uuid,p_etapa uuid,p_funcionario uuid)
returns jsonb language plpgsql as $$
declare r record; itens jsonb:='[]'; token uuid; item uuid; etapa uuid; ts timestamptz;
begin
  token := (public.assumir_materializacao_ciclo_042(p_ciclo,p_operador)->>'token')::uuid;
  if token is null then raise exception 'LEASE_PACOTE_INDISPONIVEL'; end if;
  for r in select * from public.contrato_ciclo_ocorrencias where ciclo_id=p_ciclo order by ordem loop
    item:=gen_random_uuid(); etapa:=gen_random_uuid(); ts:=r.inicio_operacional;
    itens:=itens||jsonb_build_array(jsonb_build_object('ocorrenciaId',r.id,'plano',jsonb_build_object(
      'grupo',jsonb_build_object('clienteId',p_cliente,'modalidade','normal','dataOperacional',r.data_operacional,
        'horarioChegadaComprometido',ts,'retiradaPrevista',r.conclusao_prevista,'chaveIdempotencia',gen_random_uuid(),
        'hashRequisicao',encode(sha256(convert_to(r.id::text,'UTF8')),'hex'),
        'configuracaoVersao',(select versao from public.agenda_versao_configuracao where id)),
      'atendimento',jsonb_build_object('petId',p_pet,'inicioOperacionalPlanejado',ts,
        'conclusaoOperacionalPrevista',r.conclusao_prevista,'preferenciaFuncionario','automatico',
        'funcionarioResponsavelId',p_funcionario,'petNomeSnapshot','Pet sintético de pacote',
        'petEspecieSnapshot','cao','petSexoSnapshot','macho','petPorteSnapshot','pequeno',
        'petPelagemSnapshot','curta','petTemperamentoSnapshot','calmo','valorCalculado',50,'valorFinal',50),
      'servicos',jsonb_build_array(jsonb_build_object('id',item,'servico_id',p_servico,'ordem',1,
        'origem','solicitado','nome_snapshot','Banho sintético homologação','preco_base_snapshot',50,'valor_calculado',50,'valor_final',50)),
      'etapas',jsonb_build_array(jsonb_build_object('id',etapa,'servico_etapa_id',p_etapa,'inicio_planejado',ts,
        'fim_planejado',r.conclusao_prevista,'atendimento_servico_id',item,'nome_snapshot','Banho',
        'ordem_snapshot',1,'duracao_minutos_snapshot',30,'recursos_snapshot','[]'::jsonb))
    )));
  end loop;
  return public.materializar_ciclo_contrato(p_ciclo,p_operador,itens,token);
end $$;

create function pg_temp.ocorrencias_ensaio(p_data date,p_intervalo integer,p_servico uuid)
returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('ordem',n,'data',p_data+((n-1)*p_intervalo*7),'horarioApresentado','14:00',
    'inicioOperacional','14:00','conclusaoPrevista','14:30','plano','{}'::jsonb,
    'itens',jsonb_build_array(jsonb_build_object('servicoId',p_servico,'ordinal',n))) order by n)
  from generate_series(1,2) n
$$;

create temp table contexto_pacotes (
  operador uuid,cliente text,pet text,servico uuid,etapa uuid,funcionario uuid,
  tipo text,intervalo integer,inicio date,contrato uuid,ciclo uuid,dia date,empresa uuid,unidade uuid
);

do $ensaio$
declare operador uuid:=gen_random_uuid(); cliente text; pet text; servico uuid; etapa uuid; funcionario uuid;
  pacote uuid; pacote_item uuid; tipo text; intervalo integer; inicio date;
  dados jsonb; perfil jsonb; plano jsonb; contrato uuid; ciclo uuid; novo uuid; atendimento uuid;
  resposta jsonb; emp uuid:=gen_random_uuid(); uni uuid:=gen_random_uuid(); dia date;
  modelo uuid; versao_modelo uuid;
begin
  if current_setting('kaza.whatsapp_ensaio_isolado',true) is distinct from 'true' or inet_server_addr() is not null then
    raise exception 'FIXTURE_EXIGE_BANCO_LOCAL_ISOLADO';
  end if;
  dia:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  insert into auth.users(id,email) values(operador,'ciclo-go-live@example.invalid');
  insert into public.clientes(nome,whatsapp) values('Cliente sintético de pacote','5511000000001') returning id into cliente;
  insert into public.servicos(nome,preco_base) values('Banho sintético homologação',50) returning id into servico;
  insert into public.servico_etapas(servico_id,nome,ordem,duracao_minutos,recurso)
    values(servico,'Banho',1,30,'funcionario') returning id into etapa;
  insert into public.funcionarios(nome) values('Funcionário sintético de pacote') returning id into funcionario;
  insert into mensageria_interna.empresas(id,nome) values(emp,'Empresa sintética de pacote');
  insert into mensageria_interna.unidades(empresa_id,unidade_id,nome,confirmacao_ativa) values(emp,uni,'Unidade sintética de pacote',true);
  insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id) values(cliente,emp,uni);
  insert into public.mensageria_destinatarios(cliente_id,telefone,ativo,consentimento) values(cliente,'+5511000000001',true,true);
  update public.mensageria_empresa set gerar_confirmacao_agendamento=true where id;
  update public.mensageria_eventos_catalogo set status='definido',conectavel=true where codigo='NOVO_AGENDAMENTO';
  insert into public.mensageria_modelos(codigo,nome,contexto,ativo)
    values('PACOTE_GO_LIVE','Modelo sintético de pacote','agenda',true) returning id into modelo;
  insert into public.mensageria_modelo_versoes(modelo_id,numero,estado,texto,criado_por)
    values(modelo,1,'publicada','Oi, {{NOME_TUTOR}}. {{NOME_PET}} — {{NOME_EMPRESA}}!',operador) returning id into versao_modelo;
  insert into public.mensageria_regras(evento_codigo,modelo_versao_id,nome,ativo)
    values('NOVO_AGENDAMENTO',versao_modelo,'padrao_sistema',true)
    on conflict (evento_codigo,nome) do update set modelo_versao_id=excluded.modelo_versao_id,ativo=true;
  insert into public.mensageria_whatsapp_horarios_producao(empresa_id,unidade_id,ativo,modo,modos,inicio_permitido,fim_permitido)
    values(emp,uni,true,'vespera',array['vespera'],'00:00','23:59:59');
  foreach intervalo in array array[1,2] loop
    tipo:=case intervalo when 1 then 'semanal' else 'quinzenal' end;
    inicio:=dia-35+intervalo;
    insert into public.pets(cliente_id,nome,especie,sexo,porte,pelagem,temperamento)
      values(cliente,'Pet sintético de pacote','cao','macho','pequeno','curta','calmo')
      returning id into pet;
    insert into public.pacotes(nome,tipo,ativo)
      values('Pacote sintético '||tipo,tipo,false) returning id into pacote;
    insert into public.pacote_servicos(pacote_id,servico_id,ordem_exibicao,quantidade_por_ciclo,intervalo_quantidade,
      intervalo_unidade,offset_inicial_quantidade,offset_inicial_unidade,preco_pacote_base_unitario,desconto_percentual)
      values(pacote,servico,1,2,intervalo,'semana',0,'dia',50,0) returning id into pacote_item;
    update public.pacotes set ativo=true where id=pacote;
    select jsonb_build_object('nome',nome,'especie',especie,'racaId',raca_id,'porte',porte,'pelagem',pelagem,
      'peso',peso,'temperamento',temperamento) into perfil from public.pets where id=pet;
    dados:=jsonb_build_object('chaveIdempotencia',gen_random_uuid(),'usuarioId',operador,'pacoteId',pacote,
      'pacoteVersaoEsperada',(select p.versao from public.pacotes p where p.id=pacote),'clienteId',cliente,'petId',pet,
      'petPerfilEsperado',perfil,'petSnapshot',perfil,'funcionarioResponsavelId',funcionario,'dataAncora',inicio,
      'diaSemanaFixo',extract(dow from inicio),'horarioFixo','14:00','timezone','America/Sao_Paulo',
      'modalidadeTransporte','sem_transporte','configuracaoAgendaVersao',(select versao from public.agenda_versao_configuracao where id),
      'ocupacaoAgendaVersao',(select versao from public.agenda_versao_ocupacao where id),
      'renovacaoAutomatica',true,'totalAvulso',100,'totalPacote',100,'valorContratado',100,
      'ocorrencias',pg_temp.ocorrencias_ensaio(inicio,intervalo,servico),
      'itens',jsonb_build_array(jsonb_build_object('pacoteServicoId',pacote_item,'servicoId',servico,
        'servicoNome','Banho','ordem',1,'quantidadePorCiclo',2,'intervaloQuantidade',intervalo,'intervaloUnidade','semana',
        'offsetInicialQuantidade',0,'offsetInicialUnidade','dia','precoAvulsoBaseUnitario',50,'precoAvulsoUnitario',50,
        'precoPacoteBaseUnitario',50,'precoPacoteUnitario',50,'totalAvulso',100,'totalPacote',100,'descontoPercentual',0,'regras','[]'::jsonb)));
    resposta:=public.vender_contrato(dados);
    if resposta->>'status' is distinct from 'criado' then raise exception 'VENDA %: %',tipo,resposta->>'codigo'; end if;
    contrato:=(resposta->>'contratoId')::uuid; ciclo:=(resposta->>'cicloId')::uuid;
    resposta:=pg_temp.materializar_ensaio(ciclo,operador,cliente,pet,servico,etapa,funcionario);
    if resposta->>'status' is distinct from 'materializado' then raise exception 'MATERIALIZACAO %: % / %',tipo,resposta->>'codigo',resposta->>'mensagem'; end if;
    select atendimento_id into atendimento from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo order by ordem limit 1;
    resposta:=public.receber_pacote_056(jsonb_build_object('atendimentoId',atendimento,'usuarioId',operador,'valor',100,
      'formaPagamento','pix','chaveIdempotencia',gen_random_uuid(),'dataEfetiva',dia));
    if resposta->>'status' is distinct from 'registrado' then raise exception 'PAGAMENTO %: %',tipo,resposta->>'codigo'; end if;
    insert into contexto_pacotes values(operador,cliente,pet,servico,etapa,funcionario,tipo,intervalo,inicio,contrato,ciclo,dia,emp,uni);
  end loop;
end $ensaio$;

do $ensaio$
declare c record; operador uuid; cliente text; pet text; servico uuid; etapa uuid; funcionario uuid;
  tipo text; intervalo integer; inicio date; contrato uuid; ciclo uuid; dia date;
  atendimento uuid; resposta jsonb; dados jsonb; novo uuid; pendente numeric;
begin
  for c in select * from contexto_pacotes order by contexto_pacotes.intervalo loop
    operador:=c.operador; cliente:=c.cliente; pet:=c.pet; servico:=c.servico; etapa:=c.etapa;
    funcionario:=c.funcionario; tipo:=c.tipo; intervalo:=c.intervalo; inicio:=c.inicio;
    contrato:=c.contrato; ciclo:=c.ciclo; dia:=c.dia;
    for atendimento in select atendimento_id from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo order by ordem loop
      resposta:=public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',atendimento,'usuarioId',operador,
        'statusEsperado','agendado','novoStatus','concluido'));
      if resposta->>'statusAtual' is distinct from 'concluido' then raise exception 'CONCLUSAO %: %',tipo,resposta->>'codigo'; end if;
    end loop;
    if not public.ciclo_comercial_concluido_043(ciclo) then raise exception 'CREDITOS %: ciclo inconcluso',tipo; end if;
    inicio:=inicio+intervalo*14;
    while inicio<dia+2 loop inicio:=inicio+intervalo*7; end loop;
    dados:=jsonb_build_object('contratoId',contrato,'cicloAnteriorId',ciclo,'chaveIdempotencia',ciclo,
      'usuarioId',operador,'renovacaoManual',false,'dataAncora',inicio,'diaSemanaFixo',extract(dow from inicio),
      'horarioFixo','14:00','modalidadeTransporte','sem_transporte','funcionarioResponsavelId',funcionario,
      'configuracaoAgendaVersao',(select versao from public.agenda_versao_configuracao where id),
      'ocupacaoAgendaVersao',(select versao from public.agenda_versao_ocupacao where id),
      'disponivel',true,'ocorrencias',pg_temp.ocorrencias_ensaio(inicio,intervalo,servico));
    resposta:=public.renovar_ciclo_contrato(dados);
    if resposta->>'status' is distinct from 'reservado' or resposta->>'numero' is distinct from '2' then
      raise exception 'RENOVACAO %: %',tipo,resposta->>'codigo'; end if;
    novo:=(resposta->>'cicloId')::uuid;
    if (public.renovar_ciclo_contrato(dados)->>'cicloId')::uuid is distinct from novo then raise exception 'RENOVACAO_DUPLICADA %',tipo; end if;
    resposta:=pg_temp.materializar_ensaio(novo,operador,cliente,pet,servico,etapa,funcionario);
    if resposta->>'status' is distinct from 'materializado' then raise exception 'NOVO_CICLO %: %',tipo,resposta->>'codigo'; end if;
    select atendimento_id into atendimento from public.contrato_ciclo_ocorrencias where ciclo_id=novo order by ordem limit 1;
    set local role service_role;
    perform public.mensageria_programar_lembretes_producao(c.empresa,c.unidade,'123456','654321','5511000000001');
    perform public.mensageria_programar_lembretes_producao(c.empresa,c.unidade,'123456','654321','5511000000001');
    reset role;
    if (select count(*) from public.mensageria_eventos e
        join public.mensageria_mensagens m on m.evento_id=e.id
        where e.atendimento_id=atendimento and e.evento_codigo='NOVO_AGENDAMENTO'
          and m.whatsapp_envio->>'ocorrencia'='vespera') <> 1
    then raise exception 'LEMBRETE_PACOTE_AUSENTE_OU_DUPLICADO %',tipo; end if;
    begin
      perform public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',atendimento,'usuarioId',operador,
        'statusEsperado','agendado','novoStatus','concluido'));
      raise exception 'NOVO_CICLO_NAO_BLOQUEOU_PAGAMENTO %',tipo;
    exception when sqlstate 'P0045' then null;
    end;
    if (select status from public.atendimentos where id=atendimento) is distinct from 'agendado' then
      raise exception 'NOVO_CICLO_CONCLUIDO_SEM_PAGAMENTO %',tipo; end if;
    pendente:=(public.mensageria_saldo_cobranca_producao(atendimento)->>'saldo')::numeric;
    if pendente is distinct from 100 then raise exception 'COBRANCA_PENDENTE_INCORRETA %',tipo; end if;
    resposta:=public.receber_pacote_056(jsonb_build_object('atendimentoId',atendimento,'usuarioId',operador,'valor',100,
      'formaPagamento','pix','chaveIdempotencia',gen_random_uuid(),'dataEfetiva',dia));
    if resposta->>'status' is distinct from 'registrado' then raise exception 'NOVO_PAGAMENTO %: %',tipo,resposta->>'codigo'; end if;
    if public.mensageria_saldo_cobranca_producao(atendimento) is not null then raise exception 'COBRANCA_APOS_QUITACAO %',tipo; end if;
    raise notice 'PASS_PACOTE_%: venda, materialização, quitação, créditos, renovação SQL, lembrete único, bloqueio e supressão',tipo;
  end loop;
end $ensaio$;

rollback;
