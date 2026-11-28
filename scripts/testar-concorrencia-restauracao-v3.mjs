import assert from 'node:assert/strict'
import { spawn, execFileSync } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import { createInterface } from 'node:readline'
import { setTimeout as delay } from 'node:timers/promises'

const container = process.argv[2]
const banco = process.argv[3] ?? 'postgres'
if (!/^(?:postgres|kaza_go_live_[a-z0-9_]+)$/.test(banco) || !/^kaza-go-live-pg-[a-f0-9]+$/.test(container ?? '') ||
  execFileSync('docker', ['inspect','--format','{{.HostConfig.NetworkMode}}',container], { encoding:'utf8' }).trim() !== 'none') {
  throw new Error('Use a cópia descartável da restauração em contêiner sem rede.')
}

function sessao() {
  const proc = spawn('docker', ['exec','-i',container,'psql','-XqAt','-v','ON_ERROR_STOP=1','-U','postgres','-d',banco])
  const linhas = createInterface({input:proc.stdout})
  let erro = '', pendente, sequencia = 0
  proc.stderr.setEncoding('utf8').on('data', (chunk) => { erro += chunk })
  linhas.on('line', linha => {
    if (!pendente) return
    if (linha === pendente.marca) {
      const { resolve, valores } = pendente
      pendente = undefined
      resolve(valores)
    } else pendente.valores.push(linha)
  })
  proc.on('close', (code) => pendente?.reject(new Error('psql encerrou: '+code+' '+erro.split('\n')[0])))
  return {
    query(sql) {
      if (pendente) throw new Error('Sessão ocupada')
      return new Promise((resolve, reject) => {
        const marca = 'KAZA_QUERY_DONE_' + (++sequencia)
        pendente = { marca, resolve, reject, valores: [] }
        proc.stdin.write(sql + '\n\\echo ' + marca + '\n')
      })
    },
    fechar() { proc.stdin.end() },
  }
}

const a = sessao(), b = sessao()
const um = async (s, sql) => (await s.query(sql)).at(-1)
const teste = await readFile(new URL('./testar-restauracao-whatsapp-v3.sql', import.meta.url), 'utf8')
const inicio = teste.indexOf('  convite := public.mensageria_reservar_whatsapp_producao')
const financeStart = teste.indexOf("  inicio := clock_timestamp()-interval '3 days';")
const financeEnd = teste.indexOf("  convite := public.mensageria_reservar_whatsapp_producao", financeStart)
assert.ok(inicio > 0 && financeStart > inicio && financeEnd > financeStart)

const ctx = 'kaza_go_live_fixture.contexto'
const scope = 'c.empresa,c.unidade,c.waba,c.sender'
const reservar = 'select coalesce(public.mensageria_reservar_whatsapp_producao('+scope+',c.phone)::text,\'null\') from '+ctx+' c;'
const lote = 'select public.mensageria_lote_inbox_producao(c.waba,c.sender,10)::text from '+ctx+' c;'
const cliques = 'select public.mensageria_processar_cliques_producao('+scope+',c.operador) from '+ctx+' c;'
const revalidar = 'select coalesce(public.mensageria_revalidar_cobranca_producao(c.empresa,c.unidade,c.reserva)::text,\'null\') from '+ctx+' c;'
const financeiro = valor => 'select public.registrar_recebimento_atendimento_056(jsonb_build_object(' +
  "'atendimentoId',c.financeiro,'usuarioId',c.operador,'valor',"+valor+",'formaPagamento','pix','chaveIdempotencia',gen_random_uuid(),"+
  "'dataEfetiva',(clock_timestamp() at time zone 'America/Sao_Paulo')::date))->>'status' from "+ctx+" c;"

try {
  await a.query("create schema kaza_go_live_fixture; create table "+ctx+
    "(empresa uuid,unidade uuid,operador uuid,grupo uuid,atendimento uuid,servico uuid,cliente text,pet text,destino uuid,phone text,waba text,sender text,reserva uuid,financeiro uuid);"+
    "set kaza.whatsapp_ensaio_isolado='true';\n" + teste.slice(0,inicio) +
    'insert into '+ctx+' values(emp,uni,op,grupo,atendimento,servico,cliente,pet,destino,phone,waba,sender,null,null);\nend $teste$;\ncommit;')
  await a.query('begin;')
  const convite = JSON.parse(await um(a,reservar))
  assert.ok(convite.reserva)
  assert.equal(await um(b,reservar),'null')
  await a.query('commit;')
  console.log('PASS reserva simultânea da mesma mensagem')
  await a.query("update "+ctx+" set reserva='"+convite.reserva+"'; "+
    "select public.mensageria_finalizar_whatsapp_producao(c.empresa,c.unidade,c.reserva,'aceita','wamid.simulado_convite') from "+ctx+" c;")
  const inicioBotoes = teste.indexOf('  botoes := ')
  const inicioLoop = teste.indexOf('  for n in 1..2 loop')
  const fimLoop = teste.indexOf('  if public.mensageria_processar_cliques',inicioLoop)
  assert.ok(inicioBotoes > 0 && fimLoop > inicioLoop)
  await a.query("do $cliques$ declare c "+ctx+"%rowtype; emp uuid; uni uuid; phone text; sender text; waba text; token text; inbound text; resposta jsonb;\n"+
    "begin select * into strict c from "+ctx+"; emp:=c.empresa; uni:=c.unidade; phone:=c.phone; sender:=c.sender; waba:=c.waba; "+
    "token:=(select confirmar_token from public.mensageria_whatsapp_convites_producao v join public.mensageria_tentativas t on t.mensagem_id=v.mensagem_id where t.whatsapp_reserva=c.reserva);\n"+
    teste.slice(inicioLoop,fimLoop)+"end $cliques$;")
  await a.query("insert into public.mensageria_webhooks_meta(provedor,payload_sha256,payload,classificacao,assinatura_validada_at,primeiro_recebimento_at,ultimo_recebimento_at,payload_expires_at,created_at,updated_at) select 'meta',repeat('a',64),jsonb_build_object('object','whatsapp_business_account','entry',jsonb_build_array(jsonb_build_object('id',c.waba,'changes',jsonb_build_array(jsonb_build_object('field','messages','value',jsonb_build_object('metadata',jsonb_build_object('phone_number_id',c.sender),'messages',jsonb_build_array(jsonb_build_object('id','wamid.texto_go_live','type','text')))))))), 'processavel',now(),now(),now(),now()+interval '30 days',now(),now() from "+ctx+" c;")
  await a.query("insert into public.mensageria_webhook_itens_meta(webhook_id,provedor,dedupe_key,tipo,mensagem_externa_id,tipo_mensagem,ocorrido_at,created_at,updated_at) select id,'meta','wamid.texto_go_live','mensagem_inbound','wamid.texto_go_live','text',now(),now(),now() from public.mensageria_webhooks_meta where payload_sha256=repeat('a',64);")
  await a.query('begin;')
  assert.equal(JSON.parse(await um(a,lote)).processado,1)
  assert.deepEqual(JSON.parse(await um(b,lote)),{})
  await a.query('commit;')
  console.log('PASS consumo simultâneo do mesmo evento')
  await a.query('begin;')
  assert.equal(await um(a,cliques),'2')
  assert.equal(await um(b,cliques),'0')
  await a.query('commit;')
  assert.equal(await um(a,'select at.status from public.atendimentos at join '+ctx+' c on c.atendimento=at.id;'),'confirmado')
  assert.equal(await um(a,"select count(*) from public.mensageria_mensagens m join public.mensageria_eventos e on e.id=m.evento_id join "+ctx+" c on e.empresa_id=c.empresa where m.whatsapp_envio->>'kind'='agradecimento';"),'1')
  console.log('PASS cliques simultâneos, confirmação e agradecimento único')
  const obrigado = JSON.parse(await um(a,reservar))
  assert.equal(obrigado.envio.kind,'agradecimento')
  await a.query("update "+ctx+" set reserva='"+obrigado.reserva+"'; update public.mensageria_tentativas set iniciado_at=now()-interval '3 minutes' where whatsapp_reserva='"+obrigado.reserva+"';")
  assert.equal(await um(b,'select public.mensageria_recuperar_whatsapp_producao(c.empresa,c.unidade) from '+ctx+' c;'),'1')
  assert.equal(await um(b,reservar),'null')
  const statusMeta = "jsonb_build_object('id','wamid.simulado_gratidao','status','delivered','recipient_id',c.phone,'biz_opaque_callback_data',c.reserva::text)"
  await a.query("select public.mensageria_persistir_webhook_meta(repeat('b',64),jsonb_build_object('object','whatsapp_business_account','entry',jsonb_build_array(jsonb_build_object('id',c.waba,'changes',jsonb_build_array(jsonb_build_object('field','messages','value',jsonb_build_object('metadata',jsonb_build_object('phone_number_id',c.sender),'statuses',jsonb_build_array("+statusMeta+"))))))),'processavel',jsonb_build_array(jsonb_build_object('dedupe_key','status:simulado_gratidao','tipo','status','status_meta','delivered','mensagem_externa_id','wamid.simulado_gratidao','ocorrido_at',now()))) from "+ctx+" c;")
  assert.equal(await um(b,'select public.mensageria_reconciliar_whatsapp_producao('+scope+') from '+ctx+' c;'),'1')
  assert.equal(await um(a,'select public.mensageria_reconciliar_whatsapp_producao('+scope+') from '+ctx+' c;'),'0')
  console.log('PASS recuperação de reserva interrompida e reconciliação única')
  await a.query("do $financeiro$ <<cenario>> declare c "+ctx+"%rowtype; emp uuid; uni uuid; op uuid; grupo uuid; atendimento uuid; servico uuid; cliente text; pet text; inicio timestamptz; waba text; sender text; phone text; resultado jsonb; cfg jsonb;\n"+
    "begin select * into strict c from "+ctx+"; emp:=c.empresa; uni:=c.unidade; op:=c.operador; servico:=c.servico; cliente:=c.cliente; pet:=c.pet; waba:=c.waba; sender:=c.sender; phone:=c.phone; "+
    "perform set_config('request.jwt.claims',jsonb_build_object('sub',op,'role','authenticated','app_metadata',jsonb_build_object('role','internal','whatsapp_admin',true))::text,true);\n"+
    teste.slice(financeStart,financeEnd)+"update "+ctx+" set financeiro=cenario.atendimento;\nend $financeiro$;")
  await a.query('begin;')
  const cobranca = JSON.parse(await um(a,reservar))
  assert.equal(cobranca.envio.kind,'cobranca')
  assert.equal(await um(b,reservar),'null')
  await a.query('commit;')
  await a.query("update "+ctx+" set reserva='"+cobranca.reserva+"';")
  const pid = Number(await um(a,'select pg_backend_pid();'))
  await b.query('begin;')
  assert.equal(await um(b,financeiro(60)),'registrado')
  const leitura = um(a,revalidar).then(resultado=>({resultado}),erro=>({erro}))
  let bloqueada = false
  for (let i=0;i<40&&!bloqueada;i++) {
    bloqueada = Number(await um(b,'select cardinality(pg_blocking_pids('+pid+'));')) > 0
    if (!bloqueada) await delay(15)
  }
  await b.query('commit;')
  const lida = await leitura
  if (lida.erro) throw lida.erro
  assert.equal(bloqueada,true)
  assert.equal(lida.resultado,'null')
  assert.equal(await um(a,'select public.mensageria_cancelar_cobranca_producao(c.empresa,c.unidade,c.reserva) from '+ctx+' c;'),'t')
  console.log('PASS reserva concorrente de cobrança e pagamento com lock antes da leitura final')
} finally {
  a.fechar()
  b.fechar()
}
