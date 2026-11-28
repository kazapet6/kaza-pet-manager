import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const { PGlite } = await import(process.argv[2])
const pg = new PGlite()
const mig = (arquivo) => readFile(new URL('../supabase/migrations/' + arquivo, import.meta.url), 'utf8')
const id = (n) => '00000000-0000-4000-8000-' + String(n).padStart(12,'0')
const row = async (sql, params = []) => (await pg.query(sql, params)).rows[0]
try {
  await pg.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema mensageria_interna;
    create table mensageria_interna.clientes_unidades(cliente_id text, empresa_id uuid, unidade_id uuid);
    create table mensageria_interna.acessos_unidades(usuario_id uuid, empresa_id uuid, unidade_id uuid);
    create table clientes(id text primary key,nome text);
    create table pets(id text primary key,cliente_id text,nome text);
    create table grupos_agendamento(id uuid primary key,cliente_id text,horario_chegada_comprometido timestamptz);
    create table atendimentos(id uuid primary key,grupo_agendamento_id uuid,pet_id text,inicio_planejado timestamptz,status text);
    create table mensageria_destinatarios(id uuid primary key,cliente_id text,telefone text,ativo boolean,consentimento boolean);
    create table mensageria_preferencias(destinatario_id uuid,evento_codigo text,permitido boolean);
    create table mensageria_eventos(id uuid primary key default gen_random_uuid(),evento_codigo text,chave_ocorrencia text,
      cliente_id text,pet_id text,atendimento_id uuid,contrato_id uuid,empresa_id uuid,unidade_id uuid,unique(evento_codigo,chave_ocorrencia));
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
    create function alterar_status_atendimento_com_creditos(p_intencao jsonb) returns jsonb language sql as $$
      update public.atendimentos set status=p_intencao->>'novoStatus'
      where id=(p_intencao->>'atendimentoId')::uuid and status=p_intencao->>'statusEsperado'
      returning jsonb_build_object('status','atualizado','statusAtual',status)
    $$;
    grant usage on schema mensageria_interna to service_role;
    grant select on all tables in schema mensageria_interna to service_role;
    grant select,insert,update on all tables in schema public to service_role;
  `)
  for (const arquivo of [
    '20261128112817_consumidor_whatsapp_producao.sql','20261128114106_outbox_worker_whatsapp_producao.sql',
    '20261128114405_confirmacao_whatsapp_producao.sql',
  ]) await pg.exec(await mig(arquivo))
  await pg.exec(`
    insert into clientes values ('cli','Tutor');
    insert into pets values ('pet','cli','Pet');
    insert into grupos_agendamento values ('${id(1)}','cli',now()+interval '1 day');
    insert into atendimentos values ('${id(2)}','${id(1)}','pet',now()+interval '1 day','agendado');
    insert into mensageria_interna.clientes_unidades values ('cli','${id(3)}','${id(4)}');
    insert into mensageria_interna.acessos_unidades values ('${id(5)}','${id(3)}','${id(4)}');
    insert into mensageria_destinatarios values ('${id(6)}','cli','+5511987654321',true,true);
    insert into mensageria_eventos(id,evento_codigo,chave_ocorrencia,cliente_id,pet_id,atendimento_id,empresa_id,unidade_id)
      values ('${id(7)}','NOVO_AGENDAMENTO','teste','cli','pet','${id(2)}','${id(3)}','${id(4)}');
    insert into mensageria_mensagens(id,evento_id,destinatario_id,chave_comunicacao,status)
      values ('${id(8)}','${id(7)}','${id(6)}','teste','pendente');
    insert into mensageria_modelos values ('${id(9)}',true);
    insert into mensageria_modelo_versoes values ('${id(10)}','${id(9)}','publicada','Obrigado por confirmar!');
    insert into mensageria_regras values ('${id(11)}','AGENDAMENTO_CONFIRMADO_WHATSAPP',true,'${id(10)}');
    set role service_role;
  `)
  const scope = [id(3),id(4),'12345','67890','5511987654321']
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,true)
  assert.equal((await row('select mensageria_preparar_convite_producao($1,$2,$3,$4,$5) r',scope)).r,false)
  const reservar = (escopo = scope) => row('select mensageria_reservar_whatsapp_producao($1,$2,$3,$4,$5) r',escopo)
  assert.equal((await reservar([id(20),...scope.slice(1)])).r,null)
  const { r: tentativa } = await reservar()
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
  assert.equal((await consumir()).r,2)
  assert.equal((await row('select status from atendimentos')).status,'confirmado')
  assert.equal((await row("select count(*)::int n from mensageria_mensagens where whatsapp_envio->>'kind'='agradecimento'")).n,1)
  const {r: agradecimento} = await reservar()
  assert.equal(agradecimento.envio.contexto,'wamid.clique22')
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
  assert.deepEqual((await row('select mensageria_lote_inbox_producao($1,$2,10) r',scope.slice(2,4))).r,{processado:1})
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
  await pg.exec('reset role; set role authenticated')
  await assert.rejects(reservar(),{code:'42501'})
  console.log('CICLO PROD PASS — agenda simulada, banco isolado, nenhum POST Meta')
} finally { await pg.close() }
