import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const nativo = process.argv.includes('--postgres')
const modulo = await import(process.argv[2])
let pg, segundo
if (nativo) {
  const url = new URL(process.env.KAZA_TEST_DATABASE_URL ?? '')
  if (!['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname) ||
    !/^\/kaza_whatsapp_fixture_[a-z0-9_]+$/.test(url.pathname) || url.search || url.hash) {
    throw new Error('Use um banco descartável local chamado kaza_whatsapp_fixture_*.')
  }
  url.hostname = url.hostname === 'localhost' ? '127.0.0.1' : url.hostname
  const Client = modulo.Client ?? modulo.default.Client
  const criar = async () => {
    const cliente = new Client({ connectionString: url.href, connectionTimeoutMillis: 3000 })
    await cliente.connect()
    cliente.exec = (sql) => cliente.query(sql)
    cliente.close = () => cliente.end()
    return cliente
  }
  pg = await criar()
  segundo = await criar()
  const { rows: [identidade] } = await pg.query('select current_database() db, to_regclass($1) tabela', ['public.atendimentos'])
  if (identidade.db !== url.pathname.slice(1) || identidade.tabela !== null) {
    await Promise.all([pg.close(), segundo.close()])
    throw new Error('O alvo não é a base vazia esperada.')
  }
} else {
  pg = new modulo.PGlite()
}
const mig = (arquivo) => readFile(new URL('../supabase/migrations/' + arquivo, import.meta.url), 'utf8')
const id = (n) => 'a0000000-0000-4000-8000-' + String(n).padStart(12,'0')
const row = async (sql, params = []) => (await pg.query(sql, params)).rows[0]
try {
  await pg.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema mensageria_interna;
    create table mensageria_interna.empresas(id uuid primary key,nome text);
    create table mensageria_interna.unidades(empresa_id uuid,unidade_id uuid,confirmacao_ativa boolean);
    create table mensageria_empresa(id boolean primary key,gerar_confirmacao_agendamento boolean);
    create table mensageria_variaveis_catalogo(codigo text primary key,label text,contextos text[],
      tipo text,exemplo text,obrigatoria boolean,tratamento_ausencia text,descricao_fonte text);
    create table mensageria_interna.clientes_unidades(cliente_id text, empresa_id uuid, unidade_id uuid);
    create table mensageria_interna.acessos_unidades(usuario_id uuid, empresa_id uuid, unidade_id uuid);
    create table clientes(id text primary key,nome text);
    create table pets(id text primary key,cliente_id text,nome text);
    create table grupos_agendamento(id uuid primary key,cliente_id text,horario_chegada_comprometido timestamptz);
    create table atendimentos(id uuid primary key,grupo_agendamento_id uuid,pet_id text,inicio_planejado timestamptz,status text);
    create table mensageria_destinatarios(id uuid primary key,cliente_id text,telefone text,ativo boolean,consentimento boolean);
    create table mensageria_preferencias(destinatario_id uuid,evento_codigo text,permitido boolean);
    create table mensageria_eventos(id uuid primary key default gen_random_uuid(),evento_codigo text,chave_ocorrencia text,
      cliente_id text,pet_id text,atendimento_id uuid,contrato_id uuid,empresa_id uuid,unidade_id uuid,contexto jsonb,unique(evento_codigo,chave_ocorrencia));
    create table mensageria_modelos(id uuid primary key,ativo boolean);
    create table mensageria_modelo_versoes(id uuid primary key,modelo_id uuid,estado text,texto text);
    create table mensageria_regras(id uuid primary key,evento_codigo text,ativo boolean,modelo_versao_id uuid);
    create table mensageria_mensagens(id uuid primary key default gen_random_uuid(),evento_id uuid,regra_id uuid,
      destinatario_id uuid,modelo_versao_id uuid,chave_comunicacao text unique,status text,texto_resolvido text,
      status_meta text,status_meta_at timestamptz,updated_at timestamptz,created_at timestamptz default now());
    create table mensageria_tentativas(id uuid primary key default gen_random_uuid(),mensagem_id uuid,numero int,status text,
      codigo_externo text,detalhe text,finalizado_at timestamptz,iniciado_at timestamptz default now(),unique(mensagem_id,numero));
    create table mensageria_webhooks_meta(id uuid primary key,payload jsonb,assinatura_validada_at timestamptz);
    create table mensageria_webhook_itens_meta(id uuid primary key,webhook_id uuid,tipo text,mensagem_externa_id text,
      status_meta text,tipo_mensagem text,ocorrido_at timestamptz,processamento_status text default 'pendente',
      tentativa_id uuid,mensagem_id uuid,tentativas_processamento int default 0,processado_at timestamptz,
      proxima_tentativa_at timestamptz,erro_codigo text,updated_at timestamptz,created_at timestamptz default now());
    create schema auth;
    create function auth.uid() returns uuid language sql as $$ select nullif(current_setting('fixture.uid',true),'')::uuid $$;
    create function auth.jwt() returns jsonb language sql as $$ select coalesce(nullif(current_setting('fixture.jwt',true),'')::jsonb,'{}'::jsonb) $$;
    create table atendimento_financeiro(atendimento_id uuid,isento bool);
    create table atendimento_recebimentos(atendimento_id uuid,valor numeric);
    create table contratos(id uuid,cliente_id text,pet_id text,status text,valor_contratado numeric);
    create table contrato_ciclos(id uuid,contrato_id uuid,estado text,situacao_financeira text,data_ancora_pretendida date);
    create table contrato_creditos_contexto_044(ciclo_id uuid,atendimento_atual_id uuid,atendimento_original_id uuid);
    create table contrato_credito_vinculos_044(ciclo_id uuid,atendimento_id uuid);
    create table contrato_eventos(id uuid,contrato_id uuid,tipo text,detalhes jsonb,ocorrido_em timestamptz,
      data_efetiva_recebimento date,created_at timestamptz,registrado_por uuid);
    create table mensageria_eventos_catalogo(codigo text primary key,label text,contexto text,status text,conectavel bool,descricao text);
    alter table atendimentos add column valor_final numeric;
    alter table mensageria_mensagens add column cancelamento_motivo text;
    alter table mensageria_modelos alter column id set default gen_random_uuid(), add column codigo text unique check (codigo ~ '^[A-Z][A-Z0-9_]*$'),
      add column nome text, add column contexto text, alter column ativo set default true;
    alter table mensageria_modelo_versoes alter column id set default gen_random_uuid(), add column numero bigint, add column criado_por uuid;
    alter table mensageria_regras alter column id set default gen_random_uuid(), add column nome text,
      add unique(evento_codigo,nome);
    grant usage on schema mensageria_interna to service_role;
    grant select on all tables in schema mensageria_interna to service_role;
    grant select,insert,update on all tables in schema public to service_role;
  `)
  const comercial = await readFile(new URL('../banco/032_ciclo_vida_creditos_contrato.sql', import.meta.url), 'utf8')
  const statusRpc = comercial.match(/create or replace function public\.alterar_status_atendimento_com_creditos[\s\S]*?\$\$;/i)
  assert.ok(statusRpc)
  await pg.exec(statusRpc[0])
  const financeiro = await readFile(new URL('../banco/056_recebimento_data_efetiva.sql', import.meta.url), 'utf8')
  const financeiroRpc = financeiro.match(/create function public\.financeiro_pacote_056[\s\S]*?\$\$;/i)
  assert.ok(financeiroRpc)
  if (process.env.KAZA_TEST_FINANCEIRO_045_SQL) {
    const original = await readFile(process.env.KAZA_TEST_FINANCEIRO_045_SQL, 'utf8')
    const funcao = original.match(/create(?: or replace)? function public\.financeiro_pacote_045[\s\S]*?\$\$;/i)
    assert.ok(funcao)
    await pg.exec(funcao[0])
  } else {
  await pg.exec(`create function public.financeiro_pacote_045(p_atendimento_id uuid) returns jsonb
    language sql set search_path = '' as $$
    select jsonb_build_object('cicloId',c.id,'valor',ct.valor_contratado,'situacao',c.situacao_financeira)
    from public.contrato_ciclos c join public.contratos ct on ct.id=c.contrato_id
    join public.contrato_creditos_contexto_044 u on u.ciclo_id=c.id and u.atendimento_atual_id=p_atendimento_id
  $$`)
  }
  await pg.exec(financeiroRpc[0])
  for (const arquivo of [
    '20261128112817_consumidor_whatsapp_producao.sql','20261128114106_outbox_worker_whatsapp_producao.sql',
    '20261128114405_confirmacao_whatsapp_producao.sql','20261128122840_cobrancas_whatsapp_producao.sql',
    '20261128123200_lembretes_multiplos_whatsapp_producao.sql',
  ]) await pg.exec(await mig(arquivo))
  await pg.exec(`
    insert into clientes values ('cli','Tutor');
    insert into pets values ('pet','cli','Pet');
    insert into grupos_agendamento values ('${id(1)}','cli',now()+interval '1 day');
    insert into atendimentos values ('${id(2)}','${id(1)}','pet',now()+interval '1 day','agendado');
    insert into mensageria_interna.empresas values ('${id(3)}','Empresa sintética');
    insert into mensageria_interna.clientes_unidades values ('cli','${id(3)}','${id(4)}');
    insert into mensageria_interna.acessos_unidades values ('${id(5)}','${id(3)}','${id(4)}');
    insert into mensageria_destinatarios values ('${id(6)}','cli','+5511987654321',true,true);
    insert into mensageria_eventos(id,evento_codigo,chave_ocorrencia,cliente_id,pet_id,atendimento_id,empresa_id,unidade_id)
      values ('${id(7)}','NOVO_AGENDAMENTO','teste','cli','pet','${id(2)}','${id(3)}','${id(4)}');
    insert into mensageria_mensagens(id,evento_id,destinatario_id,chave_comunicacao,status)
      values ('${id(8)}','${id(7)}','${id(6)}','teste','pendente');
    insert into mensageria_modelos values ('${id(9)}',true);
    insert into mensageria_modelo_versoes values ('${id(10)}','${id(9)}','publicada','Obrigado, {{NOME_TUTOR}}. {{NOME_PET}} — {{NOME_EMPRESA}}!');
    insert into mensageria_regras values ('${id(11)}','AGENDAMENTO_CONFIRMADO_WHATSAPP',true,'${id(10)}');
    set role service_role;
  `)
  const scope = [id(3),id(4),'12345','67890','5511987654321']
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,true)
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,false)
  const reservar = (escopo = scope) => row('select mensageria_reservar_whatsapp_producao($1,$2,$3,$4,$5) r',escopo)
  assert.equal((await reservar([id(20),...scope.slice(1)])).r,null)
  if (segundo) await pg.exec('begin')
  const { r: tentativa } = await reservar()
  if (segundo) {
    await segundo.exec('set role service_role')
    const concorrente = await segundo.query('select mensageria_reservar_whatsapp_producao($1,$2,$3,$4,$5) r',scope)
    assert.equal(concorrente.rows[0].r,null)
    await pg.exec('commit')
  }
  assert.ok(tentativa?.reserva)
  assert.equal((await reservar()).r,null)
  const {r: tokens} = await row('select mensageria_tokens_convite_producao($1,$2,$3) r',[...scope.slice(0,2),tentativa.reserva])
  assert.ok(tokens.confirmar.startsWith('KPAG1_'))
  const finalizar = (reserva, resultado, wamid) => row(
    'select mensageria_finalizar_whatsapp_producao($1,$2,$3,$4,$5) r',[...scope.slice(0,2),reserva,resultado,wamid])
  assert.equal((await finalizar(tentativa.reserva,'aceita','wamid.convite')).r,true)
  const clique = async (n, from, token = tokens.confirmar) => {
    const msg = { id: 'wamid.clique'+n,from,context:{id:'wamid.convite'},button:{payload: token} }
    const payload = { entry:[{id:'12345',changes:[{field:'messages',value:{metadata:{phone_number_id:'67890'},messages:[msg]}}]}] }
    await pg.query('insert into mensageria_webhooks_meta values($1,$2,now())',[id(n+100),payload])
    await pg.query(`insert into mensageria_webhook_itens_meta(id,webhook_id,tipo,mensagem_externa_id,tipo_mensagem,ocorrido_at)
      values($1,$2,'mensagem_inbound',$3,'button',now())`,[id(n),id(n+100),msg.id])
  }
  const consumir = () => row('select mensageria_processar_cliques_producao($1,$2,$3,$4,$5) r',[...scope.slice(0,4),id(5)])
  await clique(21,'5511987654322')
  await consumir()
  assert.equal((await row('select status from atendimentos')).status,'agendado')
  await clique(22,'5511987654321')
  await clique(23,'5511987654321')
  if (segundo) await pg.exec('begin')
  assert.equal((await consumir()).r,2)
  if (segundo) {
    const concorrente = await segundo.query('select mensageria_processar_cliques_producao($1,$2,$3,$4,$5) r',[...scope.slice(0,4),id(5)])
    assert.equal(concorrente.rows[0].r,0)
    await pg.exec('commit')
  }
  assert.equal((await row('select status from atendimentos')).status,'confirmado')
  assert.equal((await row("select count(*)::int n from mensageria_mensagens where whatsapp_envio->>'kind'='agradecimento'")).n,1)
  const {r: agradecimento} = await reservar()
  assert.equal(agradecimento.envio.contexto,'wamid.clique22')
  assert.equal(agradecimento.envio.texto,'Obrigado, Tutor. Pet — Empresa sintética!')
  assert.equal((await finalizar(agradecimento.reserva,'incerta',null)).r,true)
  assert.equal((await reservar()).r,null)
  const estado = { id: 'wamid.agradecimento', status: 'delivered',
    recipient_id: '5511987654321', biz_opaque_callback_data: agradecimento.reserva }
  const payload = { object: 'whatsapp_business_account', entry: [{ id: '12345', changes: [{
    field: 'messages', value: { metadata: { phone_number_id: '67890' }, statuses: [estado] },
  }] }] }
  await pg.query('insert into mensageria_webhooks_meta values($1,$2,now())',[id(201),payload])
  await pg.query(`insert into mensageria_webhook_itens_meta(id,webhook_id,tipo,mensagem_externa_id,status_meta,ocorrido_at)
    values($1,$2,'status',$3,'delivered',now())`,[id(200),id(201),estado.id])
  assert.equal((await row('select mensageria_reconciliar_whatsapp_producao($1,$2,$3,$4) r',scope.slice(0,4))).r,1)
  assert.equal((await row('select mensageria_reconciliar_whatsapp_producao($1,$2,$3,$4) r',scope.slice(0,4))).r,0)
  if (segundo) await pg.exec('begin')
  assert.deepEqual((await row('select mensageria_lote_inbox_producao($1,$2,10) r',scope.slice(2,4))).r,{processado:1})
  if (segundo) {
    const concorrente = await segundo.query('select mensageria_lote_inbox_producao($1,$2,10) r',scope.slice(2,4))
    assert.deepEqual(concorrente.rows[0].r,{})
    await pg.exec('commit')
  }
  assert.equal((await row("select status_meta from mensageria_mensagens where whatsapp_envio->>'kind'='agradecimento'")).status_meta,'delivered')
  await pg.exec(`
    update public.atendimentos set status='agendado';
    insert into public.mensageria_mensagens(id,evento_id,destinatario_id,chave_comunicacao,status)
      values ('${id(30)}','${id(7)}','${id(6)}','lembrete','pendente');
    insert into public.mensageria_whatsapp_horarios_producao(empresa_id,unidade_id,modo,ativo,
      antecedencia_minutos,inicio_permitido,fim_permitido)
      values ('${id(3)}','${id(4)}','antecedencia',false,60,'00:00','23:59:59');
  `)
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,false)
  await pg.exec('update public.mensageria_whatsapp_horarios_producao set ativo=true')
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,true)
  assert.equal((await reservar()).r,null)
  await pg.exec("update public.atendimentos set status='cancelado'")
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,false)
  assert.equal((await row('select status from public.mensageria_mensagens where id=$1',[id(30)])).status,'cancelada')
  await pg.exec(`
    reset role;
    select set_config('fixture.uid','${id(5)}',false);
    select set_config('fixture.jwt','{"app_metadata":{"role":"internal","whatsapp_admin":true}}',false);
    set role authenticated;
  `)
  const central = (acao, dados, unidade=id(4)) =>
    row('select mensageria_central_producao($1,$2,$3,$4) r',[id(3),unidade,acao,dados])
  const config = { ativo: true,revisao:0,atraso_dias:1,intervalo_dias:7,inicio:'00:00',fim:'23:59:59',
    template:'kaza_aviso_pendencia',rascunho:'Olá {{NOME_TUTOR}}. {{NOME_PET}}: {{VALOR_EM_ABERTO}} — {{NOME_EMPRESA}}' }
  await assert.rejects(central('salvar_cobranca',config,id(77)),{code:'42501'})
  await central('salvar_cobranca',config)
  await assert.rejects(central('publicar_cobranca',{revisao:0}),{code:'40001'})
  await central('publicar_cobranca',{revisao:1})
  await central('salvar_cobranca',{...config,revisao:2})
  await central('configurar_lembrete',{ativo:true,modo:'antecedencia',antecedencia:120,
    hora:'09:00',inicio:'00:00',fim:'23:59:59',modos:['confirmacao','vespera','mesmo_dia','antecedencia']})
  assert.equal((await central('consultar',{})).r.lembretes.modos.length,4)
  await pg.exec(`
    reset role;
    update grupos_agendamento set horario_chegada_comprometido=(((now() at time zone 'America/Sao_Paulo')::date+3)+time '15:00') at time zone 'America/Sao_Paulo';
    update atendimentos set status='agendado', inicio_planejado=(select horario_chegada_comprometido from grupos_agendamento), valor_final=100;
    set role service_role;
  `)
  const lembretes = () => row('select mensageria_programar_lembretes_producao($1,$2,$3,$4,$5) r',scope)
  assert.equal((await lembretes()).r,4)
  assert.equal((await lembretes()).r,0)
  await pg.exec(`
    update grupos_agendamento set horario_chegada_comprometido=horario_chegada_comprometido+interval '1 day';
    update atendimentos set inicio_planejado=inicio_planejado+interval '1 day';
  `)
  assert.equal((await lembretes()).r,4)
  assert.equal((await row("select count(*)::int n from mensageria_mensagens where chave_comunicacao like 'wa:agenda:%' and status='cancelada'")).n,4)
  await pg.exec(`
    update atendimentos set status='concluido',inicio_planejado=now()-interval '3 days';
    insert into atendimento_recebimentos values ('${id(2)}',40);
  `)
  assert.equal((await lembretes()).r,0)
  const enfileirar = () => row('select mensageria_enfileirar_cobranca_producao($1,$2,$3,$4,$5) r',scope)
  assert.equal((await enfileirar()).r,1)
  assert.equal((await enfileirar()).r,0)
  if (segundo) await pg.exec('begin')
  const {r: cobranca} = await reservar()
  if (segundo) {
    const concorrente = await segundo.query('select mensageria_reservar_whatsapp_producao($1,$2,$3,$4,$5) r',scope)
    assert.equal(concorrente.rows[0].r,null)
    await pg.exec('commit')
  }
  assert.equal(cobranca.envio.kind,'cobranca')
  const revalidar = () => row('select mensageria_revalidar_cobranca_producao($1,$2,$3) r',[...scope.slice(0,2),cobranca.reserva])
  assert.equal((await revalidar()).r.variaveis.VALOR_EM_ABERTO,'R$ 60,00')
  if (segundo) {
    const { rows: [{ pid }] } = await pg.query('select pg_backend_pid() pid')
    await segundo.exec('begin')
    await segundo.query('select id from public.atendimentos where id=$1 for update',[id(2)])
    await segundo.query('insert into public.atendimento_recebimentos values ($1,60)',[id(2)])
    const revalidacao = revalidar().then(result => ({ result }), error => ({ error }))
    let bloqueada = false
    for (let n = 0; n < 30 && !bloqueada; n++) {
      const espera = await segundo.query('select cardinality(pg_blocking_pids($1)) n',[pid])
      bloqueada = espera.rows[0].n > 0
      if (!bloqueada) await new Promise(resolve => setTimeout(resolve,20))
    }
    await segundo.exec('commit')
    const concluida = await revalidacao
    if (concluida.error) throw concluida.error
    assert.ok(bloqueada)
    assert.equal(concluida.result.r,null)
  } else {
    await pg.query('insert into public.atendimento_recebimentos values ($1,60)',[id(2)])
    assert.equal((await revalidar()).r,null)
  }
  assert.equal((await row('select mensageria_cancelar_cobranca_producao($1,$2,$3) r',[...scope.slice(0,2),cobranca.reserva])).r,true)
  assert.equal((await enfileirar()).r,0)
  await pg.exec(`
    insert into contratos values ('${id(40)}','cli','pet','ativo',180);
    insert into contrato_ciclos values ('${id(41)}','${id(40)}','reservado','pendente',current_date-3);
    insert into contrato_creditos_contexto_044 values ('${id(41)}','${id(2)}','${id(2)}');
  `)
  assert.equal((await row('select mensageria_saldo_cobranca_producao($1) r',[id(2)])).r.obrigacao,'ciclo:'+id(41))
  assert.equal((await enfileirar()).r,1)
  const { r: interrompida } = await reservar()
  assert.ok(interrompida?.reserva)
  await pg.query("update mensageria_tentativas set iniciado_at=now()-interval '3 minutes' where whatsapp_reserva=$1",[interrompida.reserva])
  assert.equal((await row('select mensageria_recuperar_whatsapp_producao($1,$2) r',scope.slice(0,2))).r,1)
  assert.equal((await row('select mensageria_recuperar_whatsapp_producao($1,$2) r',scope.slice(0,2))).r,0)
  assert.equal((await reservar()).r,null)
  await pg.exec("update contrato_ciclos set situacao_financeira='pago'")
  assert.equal((await row('select mensageria_saldo_cobranca_producao($1) r',[id(2)])).r,null)
  await pg.exec('reset role; set role authenticated')
  await assert.rejects(reservar(),{code:'42501'})
  console.log('CICLO PROD PASS — RPC de status 032, fixture comercial parcial, banco isolado, nenhum POST Meta')
} finally { await Promise.all([pg.close(), segundo?.close()]) }
