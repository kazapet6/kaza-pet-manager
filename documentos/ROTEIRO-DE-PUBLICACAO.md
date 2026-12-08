# Roteiro de publicação — Kaza Pet Manager

Escrito em 07/12/2026, a partir da branch `producao` (commit `3728fbf`), lendo os arquivos do projeto.
**Atualizado em 07/12/2026** com as respostas do dono (marcadas como 🟢 **Respondido pelo dono**) e com conferências no Git.
**Atualizado em 08/12/2026:** a HML agora segue a branch `homologacao` (idêntica à `producao`, commit `3728fbf`) e **se atualiza sozinha** quando chega código novo nessa branch. O ambiente `publicacao-comercial` do GitHub tem **"Required reviewers" ligado, sem bypass de administrador**.
**Atualizado em 08/12/2026 (migração concluída):** a produção **passou a ser montada pelo próprio Coolify**, a partir da branch `producao`, com `/Dockerfile.production`, **Auto Deploy desligado**. **Quem aprova a publicação é o clique do dono em "Deploy"** no Coolify. O **GitHub Actions saiu do caminho de produção** (conta com trava de cobrança). Detalhes e a volta atrás atual: `PRODUCAO-PELO-COOLIFY.md`.

> **Como ler o resto deste roteiro:** as seções 2.1, 2.3 e 2.4 e partes da 4.1 descrevem o **caminho antigo** (workflow "Publicar imagem comercial" + troca da linha `image:`). Foram mantidas como **registro histórico e como plano de reserva** caso o GitHub Actions volte. **O caminho que vale hoje está na seção 2.0.**

Código de produção: commit `f389003d6ba94e0bebb0b96d593aad4c4a00af2f` (04/12/2026), agora montado pelo Coolify a partir da `producao` (`3728fbf`, mesmo código).

## Como ler este roteiro

- ✅ **Está nos arquivos.** Foi lido e confirmado.
- ⚠️ **Não dá para saber só pelos arquivos.** É uma pergunta para o dono responder. Nada foi suposto.
- 🟢 **Respondido pelo dono.** Veio do dono, não dos arquivos. Vale como informação, mas não foi conferido por mim no Coolify nem no GitHub.
- 🧪 **A testar.** O dono indicou que ainda não se sabe se funciona.
- 🔎 **A investigar.** Item que existe e ainda não foi entendido. **Não mexer** até ser investigado.
- Regra de ouro (também no CLAUDE.md): nada vai para produção sem o "sim" do dono, e tudo passa antes pelo ambiente de testes.

## Os dois ambientes, em uma tabela

| | Testes (HML) | Produção |
|---|---|---|
| Site | hml.kazapetcare.com.br | app.kazapetcare.com.br |
| Projeto no Supabase | `jgtctzqieyorhvqxjbpk` | `fdnjhnzigveoypdkdwkq` |
| Receita da imagem (Dockerfile) | `Dockerfile.hml` | `Dockerfile.production` |
| Quem monta a imagem | Coolify, a partir da branch `homologacao`, **automático por webhook** (ver 1) | **Coolify**, a partir da branch `producao`, **só quando o dono clica em Deploy** (ver 2.0) |
| Trava de segurança | O build **falha** se a URL não for a do Supabase de testes | O build **falha** se a URL não for a do Supabase de produção |

✅ As duas travas estão no código: `Dockerfile.hml` (erros `HML_SUPABASE_URL_INVALID` e `HML_PUBLIC_KEY_REQUIRED`) e `frontend/scripts/verificar-build-producao.mjs`. Por isso é difícil misturar os dois ambientes por engano.

---

## 1. Como uma mudança de código chega ao ambiente de testes (HML)

O que os arquivos dizem (`documentos/mensageria/GO-HML-COOLIFY-20261127.md` e `Dockerfile.hml`):

1. ✅ O Claude Code altera o código numa branch de trabalho e roda `npm run build` e os testes (`npm run test:...`) em `frontend/`.
2. ✅ O workflow **"Validar imagens Coolify"** roda 7 grupos de testes e monta as duas imagens (HML e produção) com uma chave falsa, só para ver se montam e ficam "saudáveis". Ele **não publica nada**.
   - ⚠️ **Atenção:** no arquivo `.github/workflows/validar-imagens.yml`, o disparo automático está configurado para pull requests **na branch antiga** `integracao/comercial-mensageria-hml-20261127`. Como a HML agora segue a `homologacao`, **pull requests para a `homologacao` não disparam essa validação sozinhos**. Isto ainda não foi corrigido (exige alterar o arquivo do workflow, com o seu "ok"). Enquanto isso, o Claude Code roda build, lint e testes no seu computador antes de entregar.
3. ✅ A HML é montada **no Coolify**, a partir da branch **`homologacao`**, usando `Dockerfile.hml`, contexto raiz, porta 80 e as variáveis da HML.
4. ✅ As variáveis da HML (endereço do Supabase de testes e chave pública) ficam **configuradas no Coolify**, não no código.
5. ✅ Na HML, os recursos de WhatsApp ficam ligados na montagem, mas a **publicação de modelos fica desligada** por padrão. O envio real de mensagens também fica protegido.

**Situação da HML (concluída em 07/12/2026, informada pelo dono):**
- **P1 ✅ Concluída.** A HML **usa a branch `homologacao`**, com o arquivo `/Dockerfile.hml`, no ambiente **`homologacao`** do Coolify. A branch `homologacao` foi criada **idêntica à `producao`** (commit `3728fbf`) e a HML foi **trocada de branch**. O último deploy no Coolify terminou com **Success** em 07/12/2026.
- **P2 ✅ Funciona.** O **deploy automático da HML funciona por webhook**: o histórico do Coolify mostra deploys com origem **"Webhook"** bem-sucedidos (commit `419b5a7` e o commit "Valida deploy por webhook"). Ou seja, **um envio (push) para a branch `homologacao` atualiza a HML sozinho, sem túnel e sem clicar em Deploy.** Não há nada novo a configurar.
- **P3 ✅ Respondida.** A HML passou a montar a partir de uma branch **igual à `producao`** (a `homologacao`), em vez da branch antiga `integracao/…`.

**O problema antigo foi resolvido:** antes, a HML estava na branch antiga, com 63 commits a menos que a produção, e testar nela não era testar o que roda na loja. **Agora a `homologacao` e a `producao` são o mesmo commit (`3728fbf`)**, então a HML testa exatamente o código da produção. A branch antiga continua guardada no GitHub, sem ser apagada, e o trabalho da Agenda que só existia nela está na branch `agenda-guardada` (fora da produção).

**⚠️ Efeito prático do deploy automático:** cada envio para a `homologacao` **dispara um build sozinho**, e a HML e a produção ficam na **mesma VPS**. Portanto, **o horário em que a `homologacao` recebe código importa**: prefira fora do horário de pico da loja.

---

## 2. Como uma mudança chega à produção (app.kazapetcare.com.br)

### 2.0 ✅ Caminho em vigor desde 08/12/2026 (produção montada pelo Coolify)

**Estado:** `app.kazapetcare.com.br` é atendido pelo recurso **"kaza-pet-manager:producao-ouagmacfti8890y0kicxbfut"** (ambiente `production`), montado da branch **`producao`**, Dockerfile `/Dockerfile.production`, porta 80, **Auto Deploy desligado**. Conferido pelo dono: login, painel, Agenda com dados reais, menu "Mensageria" e `/healthz` = `ok`.

**Passo a passo para publicar uma versão nova:**
1. Código aprovado e testado na HML (seção 1). Anotar o SHA testado.
2. Se há mudança de banco ou de Edge Functions: backup, HML primeiro e **"sim" do dono** (seção 3), **antes** de publicar o site.
3. Com o **"sim" do dono**, avançar a branch `producao` **para o mesmo SHA testado** (`git push` pede permissão).
4. **O dono clica em "Deploy"** no recurso de produção do Coolify, em horário calmo (o build usa a mesma VPS da loja), e confere no log que o commit é o esperado.
5. Conferir `app.kazapetcare.com.br/healthz` (deve mostrar `ok`), entrar no sistema e abrir a Agenda.
6. Marcar a versão no Git com uma tag (ex.: `producao-AAAA-MM-DD`).

**Regras:** o Claude Code **nunca** clica em Deploy, nunca liga o Auto Deploy, nunca mexe no Coolify e nunca envia nada para a `producao` sem o "sim" do dono (o Coolify monta a ponta da branch no momento do clique).

**Plano de volta (serviço antigo guardado):** o serviço "Kaza Pet Comercial - 78a80a8" está **parado**, com o domínio temporário `http://antigo.189.24.21.185.sslip.io`, e imagem `f389003d6ba94e0bebb0b96d593aad4c4a00af2f`. Para voltar: editar o domínio dele de volta para `https://app.kazapetcare.com.br`, remover o domínio do recurso novo e reiniciar os dois. Detalhes em `PRODUCAO-PELO-COOLIFY.md`.

---

### 2.1 (caminho antigo, fora de uso) O que o GitHub fazia (✅ confirmado em `.github/workflows/publicar-imagem-comercial.yml`)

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

### 2.2 (caminho antigo, fora de uso) O que o Coolify fazia

> Esta seção descreve a troca da linha `image:` do serviço antigo. Hoje esse serviço está **parado** (plano de volta). Mantida como registro.

✅ Pelos documentos: o Coolify roda numa VPS (Hostinger), recebe a imagem, expõe a **porta 80**, e usa o endereço `/healthz` para saber se o site está saudável. Antes de trocar, deve-se **registrar o digest/SHA da imagem que está rodando** (para poder voltar).

**P4** 🟢 **Como a produção é trocada no Coolify (resposta do dono):**
1. Abrir o serviço **"Kaza Pet Comercial - 78a80a8"**.
2. Clicar em **Edit Compose File**.
3. Na linha **`image:`**, trocar o código (SHA) pelo da versão nova.
4. Clicar em **Save**.
5. Clicar no botão **"Restart current version"**.

⚠️ Detalhe a confirmar na primeira vez: o nome do botão ("Restart current version") sugere que ele reinicia com o arquivo salvo. Depois de reiniciar, conferir no site se a versão nova realmente subiu (ver passo 8 abaixo).

**Outras coisas que existem no Coolify de produção (🔎 a investigar, não mexer):**
- 🔎 **I-1.** A aplicação **"kaza-pet-manager:main-…"**. Não sabemos o que ela serve, nem se ela monta o site a partir da `main`. Pode ser um resto antigo ou algo ainda em uso. **Não apagar, não parar, não redeployar** antes de entender. Perguntas a responder: que endereço (domínio) ela atende? Está rodando? Recebe tráfego da loja?
- 🔎 **I-2.** O serviço **"KAZA PET - Natal 2026"**. Os documentos (`HOMOLOGACAO-CADASTRO-20261203.md`) pedem para **preservar a "página de Natal"** nas publicações. Provavelmente é ela. A confirmar, e **nunca** mexer nela durante uma publicação do sistema.
- **Regra provisória:** numa publicação, **mexer somente** no serviço "Kaza Pet Comercial - 78a80a8".

⚠️ **Perguntas que continuam abertas:**
- **P5 ✅ Respondida (08/12/2026, pelo dono):** o ambiente `publicacao-comercial` do GitHub tem **"Required reviewers" ligado, sem bypass de administrador**. Ou seja, **a publicação de produção só continua depois que o dono clicar em "Approve"**, e nem um administrador consegue pular essa etapa. (Informação do dono; o Claude Code não consegue conferir essa tela.)
- **P6.** Os documentos de 28/11 falam em "reverter para o deployment da **Vercel**". A produção hoje roda **só** no Coolify, ou a Vercel ainda existe como reserva?

### 2.3 ⚠️ Um ponto de atenção sobre o botão "Run workflow"

✅ O arquivo `publicar-imagem-comercial.yml` **não existe na `main`** (conferido no commit `29a24ed`). Ele existe nas branches mais novas, como a `producao`.

⚠️ Pela regra geral do GitHub (não está nos arquivos do projeto), um workflow de execução manual **só aparece no botão "Run workflow" quando o arquivo está na branch principal**. Se isso valer aqui, hoje o botão não apareceria. Isso é um motivo concreto para tornar a `producao` a branch principal (ou levar esses arquivos para a `main`).
- **P7.** Como você disparou a publicação da última vez? Pelo botão do site, pelo terminal (`gh workflow run`) ou outro jeito? Qual era a branch principal naquele dia?

> Correção da minha conversa anterior: eu disse que os workflows "podem mencionar a `main`". Conferi: **não mencionam**. O que importa é o contrário: eles só existem fora da `main`.

### 2.4 (caminho antigo, fora de uso) Passo a passo que era previsto para publicar

> **Substituído pela seção 2.0.** Só volta a valer se o GitHub Actions for liberado e o dono decidir retomar o workflow.

1. Código aprovado e testado na HML (seção 1). Dono diz "sim" para ir à produção.
2. Descobrir o SHA completo da branch a publicar: `git rev-parse <nome-da-branch>`.
3. No GitHub: **Actions → Publicar imagem comercial → Run workflow**, escolher a branch e colar o SHA completo. ⚠️ (ver 2.3)
4. 🟢 O ambiente `publicacao-comercial` exige aprovação (Required reviewers ligado, sem bypass): **o dono clica em "Approve"** no GitHub, depois de conferir que o SHA é o mesmo que foi testado na HML. Sem o "Approve", nada é publicado.
5. Esperar terminar. Anotar o **digest** que aparece no resumo da execução.
6. Se a versão traz mudanças no banco ou nas Edge Functions, aplicá-las **antes** de trocar o site (seção 3), com o "sim" do dono.
7. 🟢 Trocar a imagem no Coolify: serviço **"Kaza Pet Comercial - 78a80a8"** → **Edit Compose File** → trocar o SHA na linha `image:` → **Save** → **"Restart current version"**. **Antes de salvar, anotar o SHA que estava na linha** (é o caminho de volta). Esperar o `/healthz` ficar verde.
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
  - ✅ Pista no Git: um commit de 04/12 chamado **"registra migration efetivamente aplicada em producao"** (`6761feb`) adiciona justamente esse arquivo. Isso indica que ela **foi aplicada na produção**. Mas é pista, não prova: só a lista de migrations do próprio Supabase confirma. **Na HML: sem informação.**
- **P14.** 🔎 **Migration de consentimento no cadastro.** O arquivo `20261203231458_consentimento_operacional_automatico_cadastro.sql` existe em outra linha do Git (commit `e3c6d2f`, de 03/12), mas **não está na versão de produção `f389003`**. Foi aplicada no banco de produção? Se foi, o banco tem uma regra que o Git da produção **não registra**. Isso precisa ser conferido antes de qualquer mudança no cadastro de clientes.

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
- **P10** 🟢🧪 O dono diz que as migrations eram aplicadas por **scripts PowerShell**, mas o **método exato está por confirmar**. Até confirmar, vale o que está nos documentos (`psql -f` + `migration repair`, acima). **Antes da primeira migration de produção sob este roteiro, o método deve ser confirmado e escrito aqui.**
- **P11** 🟢 O comando `supabase` **não está instalado** neste computador. **Use `npx --yes supabase@2.122.1 …`** (versão fixada nos documentos). ⚠️ Ainda não se sabe se o `npx supabase` está **logado** numa conta. Se pedir login, quem faz é você, no PowerShell; o token **não** passa pelo chat.
- **P12.** Existe plano de banco do Supabase com **backup automático/PITR** (voltar a um minuto exato)? Isso muda o plano de volta. **Continua aberta.**

### 3.3 Regra para o futuro (já combinada no CLAUDE.md)

Toda mudança de banco entra como **arquivo de migration versionado no Git**, em `supabase/migrations/` com data e hora no nome, **nunca só no painel**. Primeiro na HML, depois na produção, sempre com "sim" do dono.

---

## 4. Como voltar atrás (rollback)

### 4.1 Site (frontend), é a volta mais fácil e segura

> **Volta atual (08/12/2026), a primeira a tentar:** devolver o domínio ao serviço antigo "Kaza Pet Comercial - 78a80a8" (parado, imagem `f389003…`), remover o domínio do recurso novo e reiniciar os dois (seção 2.0 e `PRODUCAO-PELO-COOLIFY.md`). **Antes de cada Deploy**, anote qual commit está rodando. O texto abaixo é o método antigo por troca de `image:`, ainda válido para o serviço antigo.

1. ✅ Cada imagem fica guardada no GHCR com o **SHA do commit** no nome. A versão antiga continua lá.
2. **Antes de cada publicação**, anotar o SHA que está na linha `image:` do Coolify.
3. 🟢 **P13 respondida pelo dono:** o pacote `ghcr.io/kazapet6/kaza-pet-manager/comercial` é **público**. Os dois SHAs conhecidos hoje:

   | | SHA completo | Commit |
   |---|---|---|
   | **Produção atual** | `f389003d6ba94e0bebb0b96d593aad4c4a00af2f` | `f389003` (04/12/2026) |
   | **Versão anterior, para voltar** | `59710b14f1296d86f19e84e33ea8d9dc55f49629` | `59710b1` (04/12/2026, "ci: valida build e testes de mensageria…") |

4. **Para voltar:** no Coolify, mesmo caminho da seção 2.2: **Edit Compose File** → trocar o SHA na linha `image:` pelo da versão anterior → **Save** → **"Restart current version"**.
5. ✅ Voltar o site **não apaga** os dados gravados pela loja. O documento diz: "preservar os cadastros gravados".

**🚨 O que conferi no Git sobre a "versão anterior" (`59710b1`):**
- Ela **não é uma versão "de antes" na mesma linha** da produção. As duas saíram do mesmo ponto (`e442643`, 03/12) e seguiram caminhos separados. Não é um problema, mas é bom saber.
- Diferença **só no site (frontend)**: 3 arquivos, 20 linhas (`App.css` e `NovoAgendamentoModal.tsx`). Em termos de uso, voltar para ela **tira**: o botão renomeado **"+ Vender pacote"** na Agenda e os ajustes da **barra de cliente/pet no tablet**.
- Mexer **no banco** não faz parte de voltar o site, então o banco continua como está. Isso é seguro enquanto o banco atual **não depender** do site novo (o código antigo e o novo usam o mesmo banco).
- ⚠️ **P15.** O dono aceita que o caminho de volta perca o ajuste do tablet e o rótulo "+ Vender pacote"? Se não, o ideal é, **antes de cada publicação futura**, anotar o SHA que estava rodando e usá-lo como volta (esse costuma ser o mais seguro).
- ⚠️ Antes de depender dessa volta, vale **testar uma vez** (com o dono, em horário sem movimento) que o SHA `59710b1` realmente sobe e fica "saudável" no Coolify. Hoje isso **não foi testado**.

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

✅ Como a HML se atualiza sozinha a cada envio na `homologacao`, o jeito mais simples de voltar é **voltar o código**: a `homologacao` volta ao commit anterior (com o "sim" do dono, pois exige `git push`) e o webhook refaz a HML. Alternativas, sempre **sem** `reset` destrutivo no Git e sem mexer em dados:
- No Coolify, **reimplantar a implantação anterior** da HML.
- Ponto seguro antigo conhecido: a branch `rollback/hml-cards-20261127` (commit `544635e`).
- A branch antiga `integracao/comercial-mensageria-hml-20261127` continua guardada no GitHub, caso um dia seja preciso apontar a HML para ela de novo.

---

## 5. Situação das perguntas (resumo)

### Respondidas
| # | Resposta |
|---|---|
| P1 | ✅ A HML usa a branch **`homologacao`** (idêntica à `producao`, `3728fbf`), `/Dockerfile.hml`, ambiente `homologacao` do Coolify. Deploy com Success em 07/12/2026. |
| P2 | ✅ **O deploy automático por webhook funciona.** Um envio para a `homologacao` atualiza a HML sozinho, sem túnel e sem clique. |
| P3 | ✅ A HML passou a montar a partir da `homologacao`, igual à `producao`. |
| P4 | 🟢 Serviço "Kaza Pet Comercial - 78a80a8" → Edit Compose File → trocar `image:` → Save → "Restart current version". |
| P11 | 🟢 `supabase` não está instalado. Usar `npx --yes supabase@2.122.1`. Login: a confirmar. |
| P5 | ✅ **"Required reviewers" ligado, sem bypass de administrador**, no ambiente `publicacao-comercial` (informado pelo dono em 08/12/2026). |
| P13 | 🟢 Pacote público. Produção: `f389003d…af2f`. Volta: `59710b14…9629`. |

### Concluídos
| Item | Situação |
|---|---|
| **Produção migrada para o Coolify** | ✅ **08/12/2026.** Recurso "kaza-pet-manager:producao-…", branch `producao`, `/Dockerfile.production`, Auto Deploy desligado, deploy manual pelo dono. Serviço antigo parado como plano de volta. |
| Aprovação da produção | 🟢 Clique do dono em **"Deploy"** no Coolify (substitui o "Approve" do GitHub, enquanto o GitHub Actions estiver bloqueado). |
| Required reviewers no ambiente `publicacao-comercial` | ✅ Ligado, sem bypass de administrador. |
| Branch `homologacao` | ✅ Criada e enviada ao GitHub, **idêntica à `producao`** (`3728fbf`). |
| HML trocada de branch no Coolify | ✅ Agora segue a `homologacao`. Deploy com Success em 07/12/2026. |
| Deploy automático da HML (webhook) | ✅ Funciona. Nada novo a configurar. |
| Branch `agenda-guardada` | ✅ Criada e enviada ao GitHub (`419b5a7`). Fora da produção. |
| Branches `docs/roteiro-publicacao` e `docs/modo-autonomo` | ✅ Enviadas ao GitHub em 07/12/2026. |
| Tag `producao-2026-12-04` | ✅ No GitHub, apontando para `f389003`. |

### Pendência nova (descoberta em 08/12/2026)
| Item | Situação |
|---|---|
| Validação automática dos pull requests | ✅ A linha do `.github/workflows/validar-imagens.yml` já inclui a `homologacao` (commit `ccb95b4`, na branch `docs/modo-autonomo`; só vale na prática quando chegar à branch alvo). ⚠️ Com o GitHub Actions bloqueado por cobrança, essa validação **não roda por enquanto**. |

### Parcialmente respondidas
| # | Situação |
|---|---|
| P9 | Pista no Git de que a migration de pacotes está **aplicada na produção**. Falta confirmar no Supabase. **HML: sem informação.** |
| P10 | 🟢🧪 "Scripts PowerShell", **método exato a confirmar** antes da próxima migration de produção. |

### Ainda abertas
| # | Pergunta |
|---|---|
| P6 | A Vercel ainda existe como reserva de produção? |
| P7 | *(Perdeu a urgência: o workflow saiu do caminho de produção em 08/12/2026.)* Como foi disparado o workflow da última vez, sabendo que ele não está na `main`? |
| P8 | Onde estão as migrations 040, 041 e 043–047 da pasta `banco/`? |
| P12 | Há backup automático/PITR no plano do Supabase de produção? |
| P14 | A migration de consentimento `20261203231458` está aplicada no banco de produção, mesmo sem estar no Git da produção? |
| P15 | O dono aceita que a volta para `59710b1` perca o ajuste do tablet e o rótulo "+ Vender pacote"? |

### Itens a investigar (não mexer)
| # | Item |
|---|---|
| I-1 | 🔎 Aplicação **"kaza-pet-manager:main-…"** no Coolify de produção. |
| I-2 | 🔎 Serviço **"KAZA PET - Natal 2026"** no Coolify de produção. |

Enquanto essas perguntas não forem respondidas, o Claude Code **não** vai supor: vai parar e perguntar antes de agir.
