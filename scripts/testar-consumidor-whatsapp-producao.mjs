import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const caminhoPglite = process.argv[2]
if (!caminhoPglite) throw new Error('Informe o URL file: do módulo @electric-sql/pglite instalado em pasta isolada.')
const { PGlite } = await import(caminhoPglite)
const db = new PGlite()

try {
  await db.exec(`
    create role anon;
    create role authenticated;
    create role service_role bypassrls;
    create table public.mensageria_eventos(id uuid primary key, empresa_id uuid, unidade_id uuid);
    create table public.mensageria_mensagens(
      id uuid primary key, evento_id uuid not null references public.mensageria_eventos,
      status_meta text, status_meta_at timestamptz, updated_at timestamptz
    );
    create table public.mensageria_tentativas(
      id uuid primary key, mensagem_id uuid not null references public.mensageria_mensagens,
      status text not null, codigo_externo text
    );
    create table public.mensageria_webhooks_meta(id uuid primary key, payload jsonb, assinatura_validada_at timestamptz);
    create table public.mensageria_webhook_itens_meta(
      id uuid primary key, webhook_id uuid not null references public.mensageria_webhooks_meta,
      tipo text not null, mensagem_externa_id text, status_meta text, tipo_mensagem text,
      ocorrido_at timestamptz, processamento_status text not null default 'pendente',
      tentativa_id uuid references public.mensageria_tentativas,
      mensagem_id uuid references public.mensageria_mensagens,
      tentativas_processamento int not null default 0,
      processado_at timestamptz, proxima_tentativa_at timestamptz, erro_codigo text, updated_at timestamptz
    );
    alter table public.mensageria_webhook_itens_meta enable row level security;
    alter table public.mensageria_webhooks_meta enable row level security;
    grant select on all tables in schema public to service_role;
    grant update on public.mensageria_mensagens, public.mensageria_tentativas to service_role;
  `)
  await db.exec(await readFile(new URL('../supabase/migrations/20261128112817_consumidor_whatsapp_producao.sql', import.meta.url), 'utf8'))
  const id = (sufixo) => '00000000-0000-4000-8000-' + String(sufixo).padStart(12, '0')
  const consult = async (sql, params) => (await db.query(sql, params)).rows[0]
  const inserirItem = async ({ n, tipo, external, status, phone = '67890', assinado = true }) => {
    const value = { metadata: { phone_number_id: phone } }
    if (tipo === 'status') value.statuses = [{ id: external, status }]
    else value.messages = [{ id: external, type: 'text' }]
    await db.query('insert into mensageria_webhooks_meta values ($1, $2, $3)', [
      id(n + 100), { object: 'whatsapp_business_account', entry: [{ id: '12345', changes: [{ field: 'messages', value }] }] },
      assinado ? new Date().toISOString() : null,
    ])
    await db.query(`insert into mensageria_webhook_itens_meta
      (id, webhook_id, tipo, mensagem_externa_id, status_meta, tipo_mensagem, ocorrido_at)
      values ($1, $2, $3, $4, $5, $6, now())`, [id(n), id(n + 100), tipo, external, status ?? null, tipo === 'status' ? null : 'text'])
  }
  const executar = async (n, reprocessar = false) => {
    await db.exec('set role service_role')
    try {
      return (await consult(
        'select mensageria_consumir_webhook_producao($1, $2, $3, $4) as estado',
        [id(n), '12345', '67890', reprocessar],
      )).estado
    } finally { await db.exec('reset role') }
  }
  await db.exec('set role anon')
  await assert.rejects(consult('select * from public.mensageria_metricas_webhook_producao()'), { code: '42501' })
  await db.exec('reset role')

  await inserirItem({ n: 1, tipo: 'mensagem_inbound', external: 'wamid.texto' })
  await inserirItem({ n: 2, tipo: 'mensagem_inbound', external: 'wamid.foradoescopo', phone: '55555' })
  await inserirItem({ n: 3, tipo: 'mensagem_inbound', external: 'wamid.semassinatura', assinado: false })
  assert.equal(await executar(1), 'processado')
  assert.equal(await executar(1), 'indisponivel')
  assert.equal(await executar(2), 'indisponivel')
  assert.equal(await executar(3), 'indisponivel')

  await inserirItem({ n: 4, tipo: 'status', external: 'wamid.status', status: 'read' })
  await inserirItem({ n: 5, tipo: 'status', external: 'wamid.status', status: 'delivered' })
  assert.equal(await executar(4), 'retry')
  assert.equal(await executar(4), 'indisponivel')
  assert.equal(await executar(4, true), 'reprocessamento_indisponivel')
  for (let vez = 2; vez <= 5; vez += 1) {
    await db.query('update mensageria_webhook_itens_meta set proxima_tentativa_at = now() where id = $1', [id(4)])
    assert.equal(await executar(4), vez === 5 ? 'falha_definitiva' : 'retry')
  }
  assert.deepEqual(await consult('select tentativa_id, mensagem_id, tentativas_processamento from mensageria_webhook_itens_meta where id=$1', [id(4)]), {
    tentativa_id: null, mensagem_id: null, tentativas_processamento: 5,
  })

  await db.query('insert into mensageria_eventos values ($1,$2,$3)', [id(10), id(11), id(12)])
  await db.query('insert into mensageria_mensagens (id, evento_id) values ($1,$2)', [id(13), id(10)])
  await db.query(`insert into mensageria_tentativas (id, mensagem_id, status, codigo_externo, meta_waba_id, meta_phone_number_id)
    values ($1,$2,'enviada','wamid.status','12345','67890')`, [id(14), id(13)])
  assert.equal(await executar(4, true), 'processado')
  assert.equal(await executar(5), 'processado')
  assert.equal((await consult('select status_meta from mensageria_mensagens where id=$1', [id(13)])).status_meta, 'read')
  assert.equal(await executar(4, true), 'reprocessamento_indisponivel')
  console.log('MIGRATION CONSUMIDOR PROD — PASS (fixture PostgreSQL WASM)')
} finally { await db.close() }
