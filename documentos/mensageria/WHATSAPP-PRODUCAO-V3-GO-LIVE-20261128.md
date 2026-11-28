# Homologação final da candidata WhatsApp v3

## Evidências da homologação

Base inicial: `45abfa1`, branch `codex/whatsapp-producao-candidata`. A correção desta entrega acrescenta os agendamentos elegíveis de pacote à fila de lembretes pelo produtor existente. O agendador executa fora da gravação comercial. O escopo atual do envio continua limitado ao número pessoal configurado.

| Verificação | Resultado |
| --- | --- |
| Concorrência PostgreSQL | Duas sessões reais no PostgreSQL 17 sem rede. Reserva e consumo exclusivos, cliques concorrentes, um agradecimento, recuperação da reserva expirada e reconciliação do resultado incerto sem reenvio. |
| Pagamento concorrente | A revalidação esperou o lock da quitação e cancelou o envio depois do commit. O teste separado do handler reproduziu um pagamento entre a resposta da revalidação e o POST simulado. Cobranças seguem desligadas. |
| Pacotes semanal e quinzenal | Venda, materialização, quitação, consumo de créditos, renovação pela RPC em modo automático, idempotência, pendência do novo ciclo, bloqueio P0045, novo pagamento, saldo suprimido e lembrete único de véspera. Uso de RPCs SQL no banco restaurado. O disparo automático da Edge de renovação e a navegação autenticada ficaram fora deste ensaio. |
| TaxiDog | Suíte do motor passou, incluindo prazo do ciclo, múltiplos pets e rejeição de ciclo indisponível. O fluxo hospedado segue pendente. |
| Docker | Build comercial local com chave pública sintética, URL canônica de produção e rede do contêiner desativada. Healthcheck, rota profunda da SPA e assets passaram. Asset inexistente retornou 404. A inspeção do bundle não encontrou padrões de credencial privilegiada. O diff preserva a agenda em cards. |
| Coolify | Painel acessível pelo túnel. Terminal integrado falhou na conexão com o servidor. O SSH direto recusou a chave disponível. O recurso paralelo e a validação hospedada ficaram pendentes. |
| Meta | `kaza_confirmacao_agendamento`, `pt_BR`, Utilidade, ativo com qualidade pendente no WABA `377176189908880`. Quatro variáveis visíveis no painel. Nenhum template de cobrança aprovado apareceu na consulta. A verificação autenticada dos botões e do vínculo Phone Number ID fica no pré-voo. |

Os seis hashes do manifesto original conferiram. SHA-256 de banco.dump: `AC1D929B119A68B57A75C94DBC06394D3AD2CBAAB48860BC2066111F92627A71`. O ensaio de referência registrou 128 tabelas, 134 rotinas, 109 triggers de tabela, 173 políticas e assinaturas agregadas de sete conjuntos críticos. A restauração local usou `--no-owner` e excluiu oito entradas do Vault e seis event triggers gerenciados. Login Auth, objetos físicos de Storage e propriedade real dos objetos continuam fora da comprovação. Veja também [recuperação v3](WHATSAPP-PRODUCAO-V3-RECUPERACAO-20261128.md).

## Efeito das cinco migrations e rollback

| Versão | Alteração | Contenção |
| --- | --- | --- |
| 20261128112817 | Colunas e índice na inbox/recibos, RPCs de consumo e métricas e grant de UPDATE por coluna. | Parar consumo, revogar execução e grant introduzido. Preservar recibos. |
| 20261128114106 | Colunas, índice e RPCs de reserva, recuperação, lote e reconciliação. | Parar despacho e revogar RPCs. Preservar reservas, tentativas e estados incertos. |
| 20261128114405 | Tabelas de convites e horários com RLS e RPCs de clique e agradecimento. | Revogar RPCs e manter os tokens e o histórico. |
| 20261128122840 | Configuração e auditoria com RLS, registros no catálogo, cobrança e Central. | Manter a flag de cobrança desligada, revogar RPCs e preservar a auditoria. |
| 20261128123200 | Modos de agenda, programação e produtor privado de lembretes de pacote. | Revogar RPCs e preservar as ocorrências já criadas. |

A DDL atua em `public` e `mensageria_interna`. A autorização consulta JWT/Auth e o processamento reaproveita rotinas comerciais. O diff não altera Vault, Storage, objetos Auth, propriedade, triggers comerciais ou event triggers gerenciados. O DDL pode acionar os event triggers existentes da plataforma. Antes da janela, conferir proprietários dos novos objetos, ACLs efetivas e os eventos gerenciados observáveis após DDL. A restauração lógica cobriu a base comercial.

Em incidente, primeiro desligar o worker e as flags do bloco abaixo. Registrar o horário, versão das Edge Functions, migrations efetivamente aplicadas e IDs de tentativas incertas em armazenamento privado. Preservar o webhook oficial ativo para receber recibos. Confirmar que o tráfego use o frontend comercial vigente. Se precisar bloquear também as rotinas SQL, no mesmo alvo autenticado do pré-voo executar:

```powershell
psql -X -w -v ON_ERROR_STOP=1 -f scripts/isolar-migrations-whatsapp-producao.sql
if ($LASTEXITCODE) { throw 'Falha na contenção SQL. Mantenha o worker parado.' }
```

A contenção é cumulativa e preserva cadastros, atendimentos, contratos, recebimentos e auditoria registrados depois do backup. Manter o histórico de migrations como aplicado. Para necessidade estrutural, preparar uma migration corretiva sobre o banco corrente e validá-la numa cópia atual. Se for preciso recuperar dados, restaurar backup ou PITR disponível em outro ambiente, comparar as chaves e os lançamentos posteriores ao ponto e reconciliar as diferenças antes de qualquer intervenção na origem. Capturar um ponto atual de recuperação antes da janela de mudança.

No PostgreSQL isolado, duas execuções consecutivas da contenção terminaram com sucesso. O acesso efetivo às RPCs verificadas e o grant de UPDATE do histórico da inbox foram removidos. A assinatura agregada de atendimentos, contratos e recebimentos permaneceu idêntica.

## Hospedagem paralela

Preparar um recurso Coolify dedicado à candidata, vinculado a este commit, com acesso privado, sem domínio público e sem mapeamento de portas do host. Usar contexto raiz, `Dockerfile.production`, porta interna `80` e healthcheck HTTP `/healthz`. Configurar `VITE_SUPABASE_URL=https://fdnjhnzigveoypdkdwkq.supabase.co` e a chave pública do projeto em `VITE_SUPABASE_PUBLISHABLE_KEY` como argumentos de build. Começar com `VITE_MENSAGERIA_PRODUCAO_LEITURA=false`. Conferir o projeto da chave no painel do Supabase. O verificador vincula o JWT anon ao projeto e, para chaves `sb_publishable_`, valida o formato. Atribuir a chave ao projeto pelo painel.

Antes de promover, testar o contêiner saudável, HTML e rotas profundas, JS/CSS, 404 de asset e os cards da Agenda com operador autorizado. Inspecionar os assets gerados e a rede do navegador para confirmar destino exclusivo do Supabase de produção e ausência de service role, token Meta ou segredo do worker. Usar somente leituras no comercial de produção nesta inspeção. Preservar os recursos correntes, páginas legais, HML, Vercel e DNS. O build local é a evidência disponível até obter acesso ao build paralelo privado na VPS.

## Pré-voo de produção

Todos os comandos abaixo dependem da autorização final. Confirmar checkout íntegro deste commit e a sessão TLS `verify-full` com CA oficial, Session Pooler e usuário `postgres.fdnjhnzigveoypdkdwkq`. O comando psql usa as variáveis privadas já preparadas para a conexão. Guardar credenciais e valores apenas no gerenciador de secrets ou no prompt privado. Verificar histórico de migrations, as tabelas e funções dependentes e a conta do operador.

- Validar a identidade da empresa/unidade e o acesso do operador. Conferir a RLS de convites, horários, configuração de cobrança e auditoria, os grants para `service_role` e a ausência de acesso direto indevido a mensagens para `anon` e `authenticated`. O PostgreSQL isolado reproduz `BYPASSRLS` para o papel gerenciado ao validar essas chamadas.
- Conferir `mensageria_interna.unidades.confirmacao_ativa`, `mensageria_empresa.gerar_confirmacao_agendamento`, o evento conectável e um modelo de agenda publicado para `NOVO_AGENDAMENTO` na regra ativa `padrao_sistema`. Na leitura de produção, o sinal global estava desligado e a regra ativa padrão não foi encontrada. Confirmar o produtor autoritativo e consentimento antes de ativar.
- Conferir JWT de gateway válido para o worker. Manter verificação JWT para as duas Edges novas e o segredo específico de cada rota. Preservar o webhook oficial existente com seu mecanismo de assinatura Meta. Validar o registro do webhook e a associação WABA/Phone Number ID por leitura autenticada da Graph API, confirmar status aprovado, categoria, quatro variáveis e os dois quick replies esperados pelo código. Confirmar também os códigos do modelo de agradecimento e a janela de resposta de 24 horas.
- Conferir os nomes de secrets do código: `WHATSAPP_PRODUCAO_EMPRESA`, `WHATSAPP_PRODUCAO_UNIDADE`, `WHATSAPP_PRODUCAO_OPERADOR`, `WHATSAPP_PRODUCAO_WABA_ID`, `WHATSAPP_PRODUCAO_PHONE_NUMBER_ID`, `WHATSAPP_PRODUCAO_META_TOKEN`, `WHATSAPP_PRODUCAO_TESTE_E164`, `WHATSAPP_CONSUMIDOR_PRODUCAO_SEGREDO`, `WHATSAPP_ENVIO_PRODUCAO_SEGREDO` e `WHATSAPP_ENVIO_PRODUCAO_EXPIRA_EM`. A plataforma injeta o URL e a service role. O processo separado precisa de `WHATSAPP_WORKER_GATEWAY_JWT` e dos segredos das rotas que usar. Não colocar esses valores no frontend.

## Comandos revisados para a janela autorizada

Carregar as flags desligadas antes de publicar qualquer Edge. Usar a CLI autenticada e o identificador explícito. Deixar `WHATSAPP_WORKER_CONSUMO=false` e `WHATSAPP_WORKER_DESPACHO_PILOTO=false` no ambiente do worker. O mesmo comando de secrets vale para o rollback operacional.

```powershell
$ref = 'fdnjhnzigveoypdkdwkq'
npx --yes supabase@2.122.1 secrets set --project-ref $ref `
  WHATSAPP_CONSUMIDOR_PRODUCAO_MANUAL=false WHATSAPP_CONSUMIDOR_PRODUCAO_AUTOMATICO=false `
  WHATSAPP_ENVIO_PRODUCAO_PILOTO=false WHATSAPP_COBRANCA_PRODUCAO_PILOTO=false
if ($LASTEXITCODE) { throw 'Falha ao configurar flags' }
```

Conferir o histórico antes de aplicar. O bloco espera as cinco versões ainda ausentes. Cada arquivo tem transação própria. Havendo falha, conferir o histórico e o catálogo e retomar apenas nas versões comprovadamente pendentes. Se o SQL confirmou e o `migration repair` falhou, reconciliar o registro da versão antes de continuar.

```powershell
if ($env:PGUSER -ne "postgres.$ref" -or $env:PGPORT -ne '5432' -or
    $env:PGSSLMODE -ne 'verify-full' -or $env:PGHOST -notmatch '\.pooler\.supabase\.com$' -or
    $env:PGDATABASE -ne 'postgres' -or -not (Test-Path -LiteralPath $env:PGSSLROOTCERT -PathType Leaf)) {
  throw 'Verifique identidade do Session Pooler, banco e CA'
}
psql -X -w -v ON_ERROR_STOP=1 -c "select current_database(), current_user, ssl from pg_stat_ssl where pid=pg_backend_pid();"
if ($LASTEXITCODE) { throw 'Verificação de conexão falhou' }

$arquivos = @(
  '20261128112817_consumidor_whatsapp_producao.sql'
  '20261128114106_outbox_worker_whatsapp_producao.sql'
  '20261128114405_confirmacao_whatsapp_producao.sql'
  '20261128122840_cobrancas_whatsapp_producao.sql'
  '20261128123200_lembretes_multiplos_whatsapp_producao.sql'
)
foreach ($arquivo in $arquivos) {
  psql -X -w -v ON_ERROR_STOP=1 -c "set lock_timeout='5s'" -f "supabase/migrations/$arquivo"
  if ($LASTEXITCODE) { throw "Migration interrompida em $arquivo" }
  $versao = $arquivo.Split('_')[0]
  npx --yes supabase@2.122.1 migration repair $versao --status applied --project-ref $ref
  if ($LASTEXITCODE) { throw "Conferir SQL aplicado e registrar $versao antes de continuar" }
}

npx --yes supabase@2.122.1 functions deploy consumidor-whatsapp-producao --project-ref $ref --use-api
if ($LASTEXITCODE) { throw 'Deploy do consumidor falhou' }
npx --yes supabase@2.122.1 functions deploy enviar-whatsapp-producao --project-ref $ref --use-api
if ($LASTEXITCODE) { throw 'Deploy do envio falhou' }
npx --yes supabase@2.122.1 functions list --project-ref $ref
if ($LASTEXITCODE) { throw 'Verificação das Edge Functions falhou' }
```

Validar no catálogo remoto pós-implantação as cinco versões, ACLs, RLS habilitada e as duas Edges ativas com JWT. Com flags desligadas, chamadas autorizadas pelo gateway devem permanecer fechadas para consumo e envio.

## Ativação progressiva

1. Sistema comercial. Liberar o frontend somente após aceitar o recurso paralelo e o teste de leitura autenticada. Manter mensageria automática desligada.
2. Recebimento e processamento. Observar o webhook atual e verificar o processamento manual de um evento conhecido antes de ligar consumidor automático. Manter o dispatcher parado.
3. Piloto pessoal. Conferir allowlist, consentimento, fila elegível, expiração curta e ausência de cobrança. Executar uma invocação controlada sem loop. Conferir wamid e callback antes de repetir. Tratar resultado incerto por reconciliação.
4. Confirmação. Processar a resposta do piloto e verificar a atualização na Agenda. Manter o dispatcher parado enquanto confere a deduplicação.
5. Agradecimento. Depois de conferir o modelo publicado, a fila e a janela de resposta, executar um despacho controlado e revisar o recibo. O dispatcher usa a mesma entrada para confirmação e agradecimento. Controlar a etapa pela fila de piloto e por invocações individuais.
6. Lembretes. Ativar modos e horários por unidade e confirmar as regras com o número de piloto antes de ligar o loop. A implementação desta candidata continua restrita ao destino pessoal configurado.
7. Cobranças. Manter `WHATSAPP_COBRANCA_PRODUCAO_PILOTO=false`. Aprovação específica, template aprovado e tratamento da corrida entre saldo e transporte são requisitos para retomar.

Nenhum comando de implantação ou ativação em produção foi executado durante a homologação.
