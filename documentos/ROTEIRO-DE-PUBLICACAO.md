# Roteiro de publicação — Kaza Pet Manager

Escrito em 07/12/2026, a partir da branch `producao` (commit `3728fbf`), lendo apenas os arquivos do projeto.
Produção atual: commit `f389003` (04/12/2026).

## Como ler este roteiro

- ✅ **Está nos arquivos.** Foi lido e confirmado.
- ⚠️ **Não dá para saber só pelos arquivos.** É uma pergunta para o dono responder. Nada foi suposto.
- Regra de ouro (também no CLAUDE.md): nada vai para produção sem o "sim" do dono, e tudo passa antes pelo ambiente de testes.

## Os dois ambientes, em uma tabela

| | Testes (HML) | Produção |
|---|---|---|
| Site | hml.kazapetcare.com.br | app.kazapetcare.com.br |
| Projeto no Supabase | `jgtctzqieyorhvqxjbpk` | `fdnjhnzigveoypdkdwkq` |
| Receita da imagem (Dockerfile) | `Dockerfile.hml` | `Dockerfile.production` |
| Quem monta a imagem | ⚠️ Coolify, a partir do código (ver 1) | GitHub Actions (ver 2) |
| Trava de segurança | O build **falha** se a URL não for a do Supabase de testes | O build **falha** se a URL não for a do Supabase de produção |

✅ As duas travas estão no código: `Dockerfile.hml` (erros `HML_SUPABASE_URL_INVALID` e `HML_PUBLIC_KEY_REQUIRED`) e `frontend/scripts/verificar-build-producao.mjs`. Por isso é difícil misturar os dois ambientes por engano.

---

## 1. Como uma mudança de código chega ao ambiente de testes (HML)

O que os arquivos dizem (`documentos/mensageria/GO-HML-COOLIFY-20261127.md` e `Dockerfile.hml`):

1. ✅ O Claude Code altera o código numa branch de trabalho e roda `npm run build` e os testes (`npm run test:...`) em `frontend/`.
2. ✅ Quando se abre um pull request para a branch `integracao/comercial-mensageria-hml-20261127`, o GitHub roda sozinho o workflow **"Validar imagens Coolify"**. Ele roda 7 grupos de testes e monta as duas imagens (HML e produção) com uma chave falsa, só para ver se montam e ficam "saudáveis". Ele **não publica nada**.
3. ✅ A HML é montada **no Coolify**, a partir de uma branch do Git: "usar a branch HML existente, `Dockerfile.hml`, contexto raiz, porta 80, variáveis HML existentes. Reexecutar build no Coolify".
4. ✅ As variáveis da HML (endereço do Supabase de testes e chave pública) ficam **configuradas no Coolify**, não no código.
5. ✅ Na HML, os recursos de WhatsApp ficam ligados na montagem, mas a **publicação de modelos fica desligada** por padrão. O envio real de mensagens também fica protegido.

⚠️ **Perguntas sobre a HML (não dá para saber pelos arquivos):**
- **P1.** Qual é o **nome exato da branch** que o Coolify usa para a HML? (Os arquivos sugerem `integracao/comercial-mensageria-hml-20261127`, mas isso é dedução.)
- **P2.** O Coolify refaz a HML **sozinho** quando a branch recebe código novo, ou alguém precisa clicar em "Deploy"/"Redeploy"?
- **P3.** Depois de criarmos a branch `producao`, a HML deve continuar numa branch própria ou passar a usar outra? (Hoje a branch da HML não é a que está em produção.)

---

## 2. Como uma mudança chega à produção (app.kazapetcare.com.br)

### 2.1 O que o GitHub faz (✅ confirmado em `.github/workflows/publicar-imagem-comercial.yml`)

- **Workflow:** "Publicar imagem comercial". Só roda **quando alguém manda**, manualmente (`workflow_dispatch`). Não roda sozinho.
- **O que você informa:** o campo `sha_aprovado`, com o **código completo do commit (40 caracteres)** que foi revisado e aprovado.
- **Trava do SHA:** o workflow compara o SHA digitado com o commit da branch escolhida. Se forem diferentes, a validação é pulada e a publicação **não acontece**. Isso evita publicar o commit errado.
- **Passo 1, `validar`:** roda os testes e monta as duas imagens, igual ao fluxo da HML.
- **Passo 2, `publicar`:**
  - Usa o **ambiente do GitHub chamado `publicacao-comercial`**. Esse ambiente pode exigir aprovação de uma pessoa antes de continuar.
  - Pega as variáveis de produção do GitHub: `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`, `VITE_MENSAGERIA_PRODUCAO_LEITURA` e, se a leitura estiver ligada, `…_EMPRESA` e `…_UNIDADE`.
  - Monta a imagem com o `Dockerfile.production`, sobe um contêiner de teste, espera ficar "saudável" e confere a página inicial e `/healthz`.
  - Publica a imagem em **`ghcr.io/kazapet6/kaza-pet-manager/comercial:<SHA completo>`**.
  - Anota no resumo da execução o **digest** da imagem (`sha256:…`), que é a "impressão digital" dela.
- ✅ **O workflow não mexe no Supabase e não avisa o Coolify.** Ele só entrega a imagem pronta no GHCR.

### 2.2 O que o Coolify faz

✅ Pelos documentos: o Coolify roda numa VPS (Hostinger), recebe a imagem, expõe a **porta 80**, e usa o endereço `/healthz` para saber se o site está saudável. Antes de trocar, deve-se **registrar o digest da imagem que está rodando** (para poder voltar).

⚠️ **Perguntas sobre o Coolify:**
- **P4.** Como o Coolify é mandado usar a imagem nova: você troca o "tag/SHA" da imagem no painel e clica em Deploy, ou existe um webhook automático? Qual é o nome do recurso do app de produção no Coolify?
- **P5.** O ambiente `publicacao-comercial` do GitHub exige **aprovação de alguém** antes de publicar? Quem aprova?
- **P6.** Os documentos de 28/11 falam em "reverter para o deployment da **Vercel**". A produção hoje roda **só** no Coolify, ou a Vercel ainda existe como reserva?

### 2.3 ⚠️ Um ponto de atenção sobre o botão "Run workflow"

✅ O arquivo `publicar-imagem-comercial.yml` **não existe na `main`** (conferido no commit `29a24ed`). Ele existe nas branches mais novas, como a `producao`.

⚠️ Pela regra geral do GitHub (não está nos arquivos do projeto), um workflow de execução manual **só aparece no botão "Run workflow" quando o arquivo está na branch principal**. Se isso valer aqui, hoje o botão não apareceria. Isso é um motivo concreto para tornar a `producao` a branch principal (ou levar esses arquivos para a `main`).
- **P7.** Como você disparou a publicação da última vez? Pelo botão do site, pelo terminal (`gh workflow run`) ou outro jeito? Qual era a branch principal naquele dia?

> Correção da minha conversa anterior: eu disse que os workflows "podem mencionar a `main`". Conferi: **não mencionam**. O que importa é o contrário: eles só existem fora da `main`.

### 2.4 Passo a passo previsto para publicar (a confirmar com as respostas acima)

1. Código aprovado e testado na HML (seção 1). Dono diz "sim" para ir à produção.
2. Descobrir o SHA completo da branch a publicar: `git rev-parse <nome-da-branch>`.
3. No GitHub: **Actions → Publicar imagem comercial → Run workflow**, escolher a branch e colar o SHA completo. ⚠️ (ver 2.3)
4. Se houver aprovação no ambiente `publicacao-comercial`, aprovar. ⚠️ (P5)
5. Esperar terminar. Anotar o **digest** que aparece no resumo da execução.
6. Se a versão traz mudanças no banco ou nas Edge Functions, aplicá-las **antes** de trocar o site (seção 3), com o "sim" do dono.
7. Trocar a imagem no Coolify para o novo SHA e esperar o `/healthz` ficar verde. ⚠️ (P4)
8. Conferir no site: login, Agenda em cards, uma venda de teste ou leitura. Anotar o resultado.
9. Marcar a versão no Git com uma tag (ex.: `producao-AAAA-MM-DD`), como fizemos com `producao-2026-12-04`.

---

## 3. Como o banco e as Edge Functions do Supabase são aplicados

### 3.1 Duas "pastas" de migrations (isso confunde, então vale entender)

| Pasta | Nome dos arquivos | Como foi usada |
|---|---|---|
| `banco/` | `002_…` até `058_…` (numeração simples) | ✅ Histórica. Os documentos mandam executar **na mão, em ordem** ("Execute 048 e depois 049"). |
| `supabase/migrations/` | `20261122220000_…` (data e hora) | ✅ É o formato oficial do Supabase. São 27 arquivos, o último é `20261204134210_whatsapp_pacotes_backend_homologado_sem_ativacao.sql`. |
| `supabase/recovered/production/` | `2026112…` | ✅ Migrations que **já estavam aplicadas em produção** e foram "recuperadas" para o Git depois. Várias terminam em `.sql.txt` (são só registro, não são para rodar). |
| `supabase/candidatas/` | nomes descritivos | ✅ Rascunhos prontos, incluindo um **rollback** de pacotes. Não são aplicados automaticamente. |

✅ Na pasta `banco/` **faltam os números 040, 041 e 043 a 047.**

⚠️ **Perguntas:**
- **P8.** Os números que faltam em `banco/` (040, 041, 043–047) existem em algum lugar? A produção já tem tudo isso aplicado?
- **P9.** A última migration (`20261204134210`, pacotes) já está aplicada **na produção** e **na HML**? Como conferir pelo painel do Supabase ou pelo comando de lista de migrations?

### 3.2 Quem aplica e com qual comando

**Produção** (✅ modelo descrito em `documentos/mensageria/WHATSAPP-PRODUCAO-V3-GO-LIVE-20261128.md`). Quem digita é o **dono**, no PowerShell dele, porque a senha do banco nunca passa pelo chat.

- Conectar pelo **Session Pooler**, porta 5432, usuário `postgres.fdnjhnzigveoypdkdwkq`, com o certificado de segurança, como no script `scripts/backup-producao-privado.ps1`.
- Cada migration é aplicada **uma de cada vez**, com limite de espera de 5 segundos para não travar a loja:

  ```powershell
  psql -X -w -v ON_ERROR_STOP=1 -c "set lock_timeout='5s'" -f "supabase/migrations/<arquivo>.sql"
  ```

- Logo depois, registra-se a versão como aplicada:

  ```powershell
  npx --yes supabase@2.122.1 migration repair <versao> --status applied --project-ref fdnjhnzigveoypdkdwkq
  ```

- **Edge Functions** (uma por vez):

  ```powershell
  npx --yes supabase@2.122.1 functions deploy <nome-da-funcao> --project-ref fdnjhnzigveoypdkdwkq --use-api
  npx --yes supabase@2.122.1 functions list --project-ref fdnjhnzigveoypdkdwkq
  ```

- **Chaves e interruptores** (os "flags" de WhatsApp) mudam com `supabase secrets set …`. Os valores secretos **nunca** vão para o código nem para o chat.
- ✅ Regra do documento: com os envios de WhatsApp **desligados** (flags em `false`) antes de publicar qualquer função nova.

**HML** (testes). ✅ Pelos relatórios, as migrations e as Edge Functions foram aplicadas **direto no projeto de testes** `jgtctzqieyorhvqxjbpk`, por uma ferramenta de apoio (não por um comando guardado no repositório). Pontos importantes:
- As Edge Functions da HML **não são cópia exata** do código do repositório. O relatório (`RELATORIO-EDGE-COMERCIAL-HML-20261127.md`) diz que a versão da HML recebe 3 ajustes: uma trava que recusa rodar fora do projeto de testes, o endereço permitido (`hml.kazapetcare.com.br` no lugar do endereço da Vercel) e exigência de login.
- ✅ Existem funções que só existem na HML (`…-hml`: `mensageria-confirmacao-hml`, `mensageria-editor-hml`, `mensageria-outbox-hml`, `enviar-whatsapp-hml`).

⚠️ **Perguntas:**
- **P10.** Quem aplicava as migrations e funções até agora (era o Codex)? Qual caminho usava para a HML: painel do Supabase, `supabase` no terminal ou outra ferramenta? Como o Claude Code deve fazer daqui para frente?
- **P11.** O Supabase CLI (`npx supabase`) já está **logado** neste computador? (Isso exige uma conta e um token, que você mesmo faz no PowerShell. Não os passe no chat.)
- **P12.** Existe plano de banco do Supabase com **backup automático/PITR** (voltar a um minuto exato)? Isso muda o plano de volta.

### 3.3 Regra para o futuro (já combinada no CLAUDE.md)

Toda mudança de banco entra como **arquivo de migration versionado no Git**, em `supabase/migrations/` com data e hora no nome, **nunca só no painel**. Primeiro na HML, depois na produção, sempre com "sim" do dono.

---

## 4. Como voltar atrás (rollback)

### 4.1 Site (frontend), é a volta mais fácil e segura

1. ✅ Cada imagem fica guardada no GHCR com o **SHA do commit** no nome. A versão antiga continua lá.
2. **Antes de cada publicação**, anotar o digest/SHA que está rodando (hoje: `f389003d6ba94e0bebb0b96d593aad4c4a00af2f`).
3. Para voltar: no Coolify, apontar o app de volta para a imagem anterior e fazer o deploy. ⚠️ (P4)
4. ✅ Voltar o site **não apaga** os dados gravados pela loja. O documento diz: "preservar os cadastros gravados".
5. ⚠️ **P13.** A imagem do commit `f389003` está mesmo no GHCR? (Dá para conferir em GitHub → Packages. Não conferi, não tenho como pelos arquivos.)

### 4.2 Edge Functions

- Mudar interruptores com `supabase secrets set …` (desliga recursos na hora, sem trocar código).
- Ou publicar de novo a versão antiga, a partir do commit anterior, com o mesmo comando `functions deploy`.

### 4.3 Banco de dados, o mais delicado

- ✅ **Não existe botão de "desfazer".** Os documentos dizem: preservar os dados e **corrigir para frente** com uma migration nova, em vez de apagar colunas que já receberam dados.
- ✅ Existem dois "freios" prontos:
  - `scripts/isolar-migrations-whatsapp-producao.sql`: desliga as rotinas das cinco migrations de WhatsApp de 28/11, sem apagar dados.
  - `supabase/candidatas/whatsapp_pacotes_backend_rollback.sql`: desfaz a migration de pacotes de 04/12 **só se as regras novas ainda não foram usadas**. Ele confere "impressões digitais" das funções e **recusa rodar** se algo mudou.
- ✅ **Antes de qualquer mudança de banco em produção:** fazer o backup com `scripts/backup-producao-privado.ps1` (o último foi guardado no cofre VeraCrypt, em 07/12/2026) e testar a restauração.
- ⚠️ Sem PITR (P12), o backup é o único jeito de recuperar dados e ele só vale até a hora em que foi feito. Mudanças da loja depois dele **seriam perdidas** numa restauração.

### 4.4 HML

✅ A branch `rollback/hml-cards-20261127` (commit `544635e`) é o ponto seguro conhecido para a HML. No Coolify, voltar para a implantação anterior, **sem** `reset` destrutivo no Git e sem mexer em dados.

---

## 5. Perguntas em aberto (resumo)

| # | Pergunta |
|---|---|
| P1 | Qual é o nome exato da branch que a HML usa no Coolify? |
| P2 | A HML se refaz sozinha ou precisa de clique em "Deploy"? |
| P3 | A HML continua na branch atual ou muda para outra? |
| P4 | Como o Coolify é mandado usar a imagem nova de produção? Qual o nome do recurso? |
| P5 | O ambiente `publicacao-comercial` do GitHub exige aprovação? De quem? |
| P6 | A Vercel ainda existe como reserva de produção? |
| P7 | Como foi disparado o workflow da última vez, sabendo que ele não está na `main`? |
| P8 | Onde estão as migrations 040, 041 e 043–047 da pasta `banco/`? |
| P9 | A migration `20261204134210` está aplicada na produção e na HML? |
| P10 | Qual caminho aplicava migrations/funções antes (Codex) e qual usaremos agora? |
| P11 | O Supabase CLI está logado neste computador? |
| P12 | Há backup automático/PITR no plano do Supabase de produção? |
| P13 | A imagem de `f389003` está no GHCR? |

Enquanto essas perguntas não forem respondidas, o Claude Code **não** vai supor: vai parar e perguntar antes de agir.
