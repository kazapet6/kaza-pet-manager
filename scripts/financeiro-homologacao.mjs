// F10: executar somente em HML. Nenhuma migration, deploy ou persistência.
import { readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'

const HML = 'jgtctzqieyorhvqxjbpk'
const raw = process.env.FINANCEIRO_HML_DATABASE_URL
function falhar(msg) { console.error(msg); process.exit(1) }
if (!raw) falhar('Informe FINANCEIRO_HML_DATABASE_URL em variável de ambiente protegida.')
let url
try { url = new URL(raw) } catch { falhar('URL HML inválida.') }
if (!['postgres:','postgresql:'].includes(url.protocol) || url.pathname !== '/postgres' || (url.port && url.port !== '5432')) falhar('Somente conexão PostgreSQL HML direta ou pooler de sessão.')
const usuario = decodeURIComponent(url.username)
const direto = url.hostname === 'db.'+HML+'.supabase.co' && usuario==='postgres'
const pooler = url.hostname.endsWith('.pooler.supabase.com') && usuario==='postgres.'+HML
if (!(direto||pooler) || !url.password || url.hash || [...url.searchParams.keys()].some(k=>k!=='sslmode')) falhar('Destino não corresponde ao projeto HML autorizado.')
const env = Object.fromEntries(Object.entries(process.env).filter(([k])=>!k.startsWith('PG')&&k!=='FINANCEIRO_HML_DATABASE_URL'))
Object.assign(env,{PGHOST:url.hostname,PGPORT:'5432',PGDATABASE:'postgres',PGUSER:usuario,PGPASSWORD:decodeURIComponent(url.password),PGSSLMODE:'require',PGCONNECT_TIMEOUT:'10'})
if (process.env.FINANCEIRO_HML_SSLROOTCERT) { env.PGSSLROOTCERT=process.env.FINANCEIRO_HML_SSLROOTCERT;env.PGSSLMODE='verify-full' }
const raiz=fileURLToPath(new URL('../supabase/financeiro/',import.meta.url))
const ddl=['f01/001_fundacao.sql','f02/001_integracao_prospectiva.sql','f03/001_contas_receber.sql','f04/001_adaptadores.sql','f05/001_despesas.sql','f06/001_caixa_taxas.sql','f07/001_ajustes.sql','f08/001_relatorios.sql','f09/001_recibos_cobrancas.sql','f04b/001_transacoes_comerciais.sql','f07b/001_autorizacao.sql','f08b/001_api_despesas.sql','f04c/001_adiantamentos.sql','f04c/003_relatorios_adiantamento.sql','f04d/001_gate_pacotes.sql','f08c/001_recebimentos_agrupados.sql','f04e/001_integridade_comercial.sql','f04f/001_obrigacao_na_venda.sql','f04g/001_cancelar_adiantamento.sql','f08d/001_api_caixa.sql','f04h/001_competencia_pacotes.sql','f04i/001_previa_cancelamento_pacote.sql']
const contagens=[22,14,27,10,17,10,10,9,10,10,10,12,12,10,16,8,9,12,11,13]
const etapas=['f01','f02','f03','f04','f05','f06','f07','f08','f09','f04b','f07b','f08b','f04c','f04d','f08c','f04e','f04f','f04g','f08d','f04h']
const guard = "DO $guard$ BEGIN IF EXISTS(SELECT 1 FROM pg_namespace WHERE nspname='financeiro_interno') OR to_regprocedure('public.financeiro_painel_f08(date,date)') IS NOT NULL OR to_regprocedure('public.financeiro_recibo_f09(uuid)') IS NOT NULL OR to_regprocedure('public.financeiro_autorizar_ajuste_f07b(uuid,text)') IS NOT NULL OR to_regprocedure('public.financeiro_despesas_f08b(text,jsonb)') IS NOT NULL OR to_regprocedure('public.financeiro_situacao_cliente_f04d(text)') IS NOT NULL OR to_regprocedure('public.financeiro_receber_f08c(text,jsonb)') IS NOT NULL OR to_regprocedure('public.financeiro_caixa_f08d(text,jsonb)') IS NOT NULL OR to_regprocedure('public.financeiro_previa_cancelamento_ciclo_f04i(uuid)') IS NOT NULL THEN RAISE EXCEPTION 'FINANCEIRO_HML_NAO_ESTA_LIMPO'; END IF; END $guard$;"
const ler=p=>readFileSync(join(raiz,p),'utf8')
for (let i=0;i<etapas.length;i++) {
 const etapa=etapas[i].toUpperCase()
 // F01 testa ACL antes da fachada de leitura. Demais suítes usam DDL final.
 const sql=[guard,'BEGIN;', "SET LOCAL statement_timeout='45s';","SET LOCAL lock_timeout='3s';",...ddl.slice(0,i===0?7:ddl.length).map(ler),ler(etapa.toLowerCase()+'/002_testes.sql'),'ROLLBACK;',guard].join('\n')
 const r=spawnSync('psql',['-X','-q','-v','ON_ERROR_STOP=1'],{input:sql,encoding:'utf8',env,timeout:90000,maxBuffer:4*1024*1024})
 if(r.error||r.status!==0) { console.error(etapa+' FALHOU. Conexão encerrada; conferir rollback e ambiente HML.'); falhar('Detalhes da falha: '+(r.stderr||'psql indisponível').replaceAll(raw,'[redigido]').replaceAll(env.PGPASSWORD,'[redigido]').slice(-3000)) }
 console.log(etapa+' PASS — '+contagens[i]+' cenários, rollback e schema ausente.')
}
console.log('PASS 252 cenários SQL; nenhuma instalação persistente.')
