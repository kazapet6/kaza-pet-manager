# Modo autônomo — fluxo adotado (atualizado em 08/12/2026)

Escrito em 07/12/2026 e **atualizado em 08/12/2026** com o que o dono concluiu: a branch `homologacao` existe, a HML já segue essa branch, o deploy automático da HML funciona e o "Required reviewers" está ligado. O que ainda falta está na seção 7.

## Situação (08/12/2026)

| Item | Situação |
|---|---|
| **Required reviewers** no ambiente `publicacao-comercial` | ✅ **Concluído.** Ligado, **sem bypass de administrador** (informado pelo dono). |
| **Branch `homologacao`** | ✅ **Concluído.** Criada e enviada ao GitHub, **idêntica à `producao`** (commit `3728fbf`). |
| **HML trocada de branch** | ✅ **Concluído.** A HML agora segue a `homologacao`. O deploy no Coolify terminou com **Success** em 07/12/2026. |
| **Deploy automático da HML** | ✅ **Funciona.** O histórico do Coolify mostra deploys com origem "Webhook" bem-sucedidos. Um envio para a `homologacao` atualiza a HML sozinho, sem túnel e sem clicar em Deploy. |
| **Branch `agenda-guardada`** | ✅ **Concluído.** Criada e enviada ao GitHub (`419b5a7`). O trabalho da Agenda está preservado e fora da produção. |
| **Branches `docs/roteiro-publicacao` e `docs/modo-autonomo`** | ✅ Enviadas ao GitHub em 07/12/2026. |

## Decisões do dono

| Tema | Decisão |
|---|---|
| **D1, os commits da Agenda da HML antiga** | **Preservar** na branch **`agenda-guardada`**, **sem levar para produção por enquanto.** |
| **Atualização da HML (seção 3)** | **Automática, por webhook.** A "Opção A" já está funcionando; **nada novo a configurar.** *(Em 07/12 o dono tinha decidido continuar clicando em Deploy; em 08/12 viu no histórico do Coolify que o webhook já funciona e isso passou a valer.)* |
| **VPS** | A HML e a produção ficam **na mesma VPS** (servidor "localhost" do Coolify). Builds da HML competem com a produção por processador e memória. |
| **Envio ao GitHub** | Continua pedindo permissão a cada `git push`. As branches acima foram enviadas com o "sim" do dono. |

Objetivo do dono: **aprovar muito menos coisas no dia a dia, mantendo a produção protegida.**

---

## 1. Permissões (`.claude/settings.json`)

O arquivo [`.claude/settings.json`](../.claude/settings.json) diz ao Claude Code o que ele pode fazer **sem perguntar**, o que ele **sempre pergunta** e o que ele **nunca lê**. Quando um comando não está em nenhuma lista, o Claude Code pergunta por padrão.

O arquivo repete as regras duas vezes: uma para o terminal `Bash` e outra para o `PowerShell`, porque o Claude Code pode usar qualquer um dos dois neste computador.

### 1.1 Liberado sem perguntar (`allow`)

| Regra | O que significa em português |
|---|---|
| `Read`, `Glob`, `Grep` | Ler arquivos, procurar arquivos pelo nome e procurar textos dentro deles. Não altera nada. |
| `npm run build *` | Montar o sistema (build) para ver se compila. |
| `npm run lint *` | Rodar a verificação de estilo e erros comuns de código. |
| `npm run test*` | Rodar os testes automáticos. Está **sem espaço antes do `*`** de propósito: assim também vale para `npm run test:motor`, `npm run test:agenda` etc. (com espaço, esses não seriam liberados). |
| `git status *`, `git diff *`, `git log *` | Ver o estado do projeto, o que mudou e o histórico. Só leitura. |
| `git show *`, `git rev-parse *`, `git rev-list *`, `git merge-base *`, `git branch --show-current` | Outras consultas de leitura do Git (ver um commit, contar commits, ver em que branch estou). **Não estavam na sua lista:** acrescentei por serem só leitura e necessárias para eu conferir as coisas sozinho. Se preferir, é só apagar essas linhas. |
| `git add *` | Separar arquivos para o próximo commit (só no seu computador). |
| `git commit *` | Guardar uma versão no histórico (só no seu computador). |
| `git switch -c *`, `git checkout -b *` | **Criar** uma branch nova. Repare que **não** libero `git checkout` solto, porque ele também pode jogar fora alterações. |

### 1.2 Sempre pergunta (`ask`)

| Regra | Por que pergunta |
|---|---|
| `git push *` | Enviar código ao GitHub. |
| `psql *` | Conversar direto com um banco de dados. |
| `supabase *`, `npx supabase *`, `npx --yes supabase *` | Qualquer comando do Supabase (banco, funções, chaves). |
| `docker *` | Montar ou rodar contêineres. |
| `rm *`, `rmdir *`, `del *`, `Remove-Item *` | Apagar arquivos ou pastas. |
| `git reset *`, `git clean *`, `git restore *` | Comandos do Git que podem **descartar trabalho** não guardado. **Acrescentei por segurança.** |
| `gh *` | O comando do GitHub no terminal. Ele pode **disparar a publicação de produção** (`gh workflow run`) e mexer em configurações. **Acrescentei por segurança.** |
| `curl *`, `Invoke-WebRequest *`, `Invoke-RestMethod *` | Chamar endereços da internet, inclusive o painel do Coolify. **Acrescentei por segurança**, para ninguém publicar no Coolify "pela porta dos fundos". |

### 1.3 Nunca lê (`deny`)

| Regra | O que significa |
|---|---|
| `Read(**/.env)`, `Read(**/.env.local)` | O Claude Code **não abre** arquivos de configuração que costumam guardar chaves. Isso reforça a regra "nunca mexer em senhas". Os arquivos `.env.*.example` (só exemplos, sem valores reais) continuam legíveis. **Acrescentei por segurança.** |

### 1.4 O que ficou de fora (de propósito)

- **Editar arquivos de código** não está na lista `allow`. Pela sua lista, o Claude Code continuaria perguntando a cada alteração de arquivo. Para o dia a dia sem perguntas, o caminho é ligar o modo **"Aceitar edições"** (Accept edits) no próprio aplicativo, que vale só para a conversa em andamento e não para o projeto. Se preferir deixar fixo no projeto, posso propor uma regra limitada às pastas `frontend/`, `supabase/` e `documentos/`.
- **Nada** que publique em produção está liberado. Não há regra liberando `git push`, `gh`, `docker`, Coolify nem Supabase.
- **`npm ci`/`npm install`** também não estão liberados (baixam programas da internet). Peço quando precisar.

---

## 2. Fluxo de trabalho proposto: da ideia à produção

### 2.1 As três "linhas" de código

| Branch | Para que serve |
|---|---|
| `producao` | O código que **roda na loja agora** (hoje no commit `3728fbf`; a versão rodando é `f389003`). Só anda para frente quando uma versão já foi aprovada na HML. |
| `homologacao` (**nova**) | A HML segue esta branch. Começa **idêntica à `producao`**. É onde cada mudança nova fica "em teste". |
| `feature/…`, `fix/…`, `docs/…` | Branches de trabalho do Claude Code. Uma por assunto. |

### 2.2 O caminho de uma mudança

1. **O Claude Code cria uma branch de trabalho** a partir da `homologacao` e altera o código nela. *(Sem perguntar.)*
2. **Roda sozinho** build, lint e testes. Só segue se tudo passar. *(Sem perguntar.)*
3. **Guarda a versão** com commits locais, com uma explicação curta do que mudou e como foi testado. *(Sem perguntar.)*
4. **Pede 1 permissão** para enviar a branch ao GitHub (`git push`), e depois outra para juntá-la na `homologacao`. Quando a `homologacao` recebe o código, **a HML se atualiza sozinha** (webhook, seção 3). *(É a "pergunta" do dia a dia; ver nota abaixo.)*
5. **O dono testa na HML** (hml.kazapetcare.com.br) e diz se está bom. **O build leva alguns minutos** depois do envio.
6. **Se tem mudança de banco:** o arquivo de migration vai junto no Git. Aplicar na HML primeiro. Na produção, só com o "sim" do dono (regra fixa, seção 4).
7. **Aprovado na HML:** a `producao` é avançada **para o mesmo commit (SHA) que foi testado**. Assim, o que vai para a loja é exatamente o que foi visto na HML.
8. **Publicação:** o workflow "Publicar imagem comercial" roda com esse SHA, o dono dá o **"Approve"** no GitHub, e o dono troca a linha `image:` no Coolify (roteiro, seção 2.2).

> **Nota sobre o push:** você pediu que `git push` continue perguntando. Então cada envio ao GitHub gera uma pergunta. Se isso incomodar, uma regra **limitada** (`git push origin homologacao`, liberando só a HML) é segura, porque a HML não afeta a loja. Não ativei isso; fica como sugestão para você decidir.

### 2.3 Migração da HML (da branch antiga para a `homologacao`) — ✅ concluída em 07/12/2026

Até 07/12 a HML seguia `integracao/comercial-mensageria-hml-20261127`. Conferi no Git, antes da troca:

- Essa branch estava **63 commits atrás da produção**. A HML **não era** um teste fiel da loja. **Agora é:** a `homologacao` é o mesmo commit da `producao`.
- Ela tem **9 commits que a produção não tem** (editar tutor sem sair do agendamento, vender contrato pela Agenda, correções de duplo envio, testes, e um commit vazio de teste do webhook). O 10º commit dos "10" (cadastro rápido) a produção já tem.
- O `Dockerfile.hml` é **idêntico** nas duas, então a nova branch monta do mesmo jeito.

**✅ Decisão do dono (D1): preservar, sem levar para produção por enquanto.**
- Criei, **só no computador do dono**, a branch **`agenda-guardada`**, apontando para `419b5a7` (a ponta da HML antiga). Ela guarda **exatamente** o trabalho da Agenda, sem conflitos.
- Contagem exata dos "10 commits só da HML antiga": **1** (cadastro rápido, `07a1cb7`) a produção **já tem** com outro código; **1** é um commit de junção (`419b5a7`); **8** têm conteúdo próprio (editar tutor, vender contrato pela Agenda, correções de duplo envio, testes, um workflow de testes e o commit vazio do webhook).
- A `homologacao` **não** inclui esse trabalho: ela começa **idêntica à `producao`**. Se um dia o dono quiser testar esse trabalho, eu o trago de lá como **uma mudança normal em teste**, passando pelo fluxo.
- A branch antiga `integracao/comercial-mensageria-hml-20261127` continua existindo no GitHub, **sem ser apagada**.

**Passo a passo (todos concluídos):**

1. ✅ **Criar** a branch `homologacao` a partir da `producao` e enviá-la ao GitHub.
2. ✅ **Não apagar nem mudar** a branch antiga. Ela continua no GitHub, como "caminho de volta".
3. ✅ No Coolify, ambiente `homologacao`, aplicativo da HML: campo da **branch** trocado para `homologacao`, **Save** e **Deploy** (feito pelo dono). Deploy do commit `3728fbf` com **Success** em 07/12/2026.
4. ⏳ **A conferir (se ainda não foi feito):** `https://hml.kazapetcare.com.br/healthz` mostrando "ok", entrar no sistema e abrir a Agenda.
5. **Se algo der errado no futuro:** voltar o campo da branch para `integracao/comercial-mensageria-hml-20261127` e fazer Deploy. A HML volta ao que era. Nada se perde.

**⚠️ Atenção:** o código da `producao` é mais novo que o **banco da HML**. Se o banco da HML não tiver as migrations mais recentes (por exemplo a de pacotes de 04/12), algumas telas ou funções podem falhar **na HML**. Isso não afeta a loja. Mas é preciso comparar o banco da HML com o da produção **antes** de confiar na HML (pergunta P9 do roteiro, ainda sem resposta para a HML).

### 2.4 Quanto custa

**R$ 0 a mais.** Todos os itens abaixo já existem ou são gratuitos:

- Criar branches no GitHub: grátis.
- Coolify: roda na sua VPS, que você já paga. Não tem mensalidade extra.
- Banco da HML: o projeto de testes no Supabase que já existe.
- Testes e build: rodam no seu computador (e, na publicação, nos servidores gratuitos do GitHub Actions, como hoje).

**Único "custo" escondido:** cada build da HML usa **processador e memória da VPS**. O dono **confirmou que a HML e a produção ficam na mesma VPS**, então um build da HML pode deixar a loja um pouco mais lenta por alguns minutos. Como o deploy da HML agora é **automático a cada envio na `homologacao`**, o que importa é **em que horário o Claude Code envia código para essa branch**: **fora do horário de pico da loja.**

---

## 3. Atualização automática da HML — ✅ já funciona, nada novo a configurar

**Como funciona hoje (confirmado pelo dono no histórico do Coolify):**

- Cada vez que chega código novo na branch **`homologacao`**, o GitHub avisa o Coolify por **webhook** e o Coolify refaz a HML **sozinho**. No histórico do Coolify aparecem deploys com origem **"Webhook"** bem-sucedidos (o commit `419b5a7` e o commit vazio "Valida deploy por webhook", `b1ecd1e`).
- **Não é preciso túnel nem clicar em Deploy** para a HML se atualizar. O painel do Coolify continua sendo aberto só por túnel, mas isso não atrapalha o aviso do GitHub.
- É **grátis** e não exige nenhuma mudança agora.

**O que isso muda no dia a dia:**

1. Quando o Claude Code enviar código para a `homologacao` (com a sua permissão de `git push`), a HML começa a ser refeita **na hora**. Leva alguns minutos.
2. Como a HML e a produção estão na **mesma VPS**, o Claude Code deve enviar para a `homologacao` **fora do horário de pico** da loja.
3. O webhook só refaz o aplicativo cuja **branch configurada** é a que recebeu código. Enviar código para a `producao` **não** refaz a HML, e a produção usa imagem pronta (não monta a partir do Git), então **não é afetada**.
4. A **produção continua sem deploy automático**: ela só muda quando o dono clica em "Approve" no GitHub e troca a linha `image:` no Coolify (seção 4).

**Fica registrado como encerrado:** a comparação entre "Opção A (webhook)" e "Opção B (Watchtower)" e a dúvida sobre se o webhook funcionava. A Opção A é a que está em uso.

---

## 4. Produção: regra fixa de aprovação (também no CLAUDE.md)

O dono aprova **somente em dois pontos**:

1. O botão **"Approve"** do ambiente `publicacao-comercial` no GitHub.
2. O **"sim"** claro para **mudar o banco real** (produção).

Fora desses dois pontos, o Claude Code **nunca** publica nem altera produção, e **nunca aprova nada no lugar do dono**. A troca da linha `image:` no Coolify de produção é feita pelo dono.

**✅ Proteção ligada (P5, concluída):** o ambiente `publicacao-comercial` tem **"Required reviewers" ligado, sem bypass de administrador** (informado pelo dono em 08/12/2026). O botão "Approve" existe, e nem um administrador consegue pular essa etapa. O Claude Code não consegue conferir essa tela; vale o dono olhar de vez em quando que o ajuste continua lá.

---

## 5. O que ainda pode dar errado (máximo 5)

1. **A HML não é igual à produção.** O banco e as funções da HML podem ser diferentes dos de produção. Passar na HML não garante que funciona na loja.
2. **O banco não tem "desfazer".** Uma mudança de banco errada afeta a loja. O backup só recupera até a hora em que foi feito (e não se sabe se há backup automático no Supabase: P12).
3. **Erro humano ao trocar o SHA no Coolify**, ou aprovar o "Approve" sem conferir que o SHA é o testado.
4. **Os testes automáticos não pegam tudo.** Eles não testam o banco real nem as telas no tablet. "Build passou" não significa "está funcionando".
5. **Tudo numa máquina só.** Builds da HML dividem a VPS com a produção (confirmado pelo dono), e agora **começam sozinhos** a cada envio na `homologacao`; e existem itens no Coolify que ainda não entendemos ("kaza-pet-manager:main-…" e "KAZA PET - Natal 2026") e que não devem ser mexidos sem querer.

## 6. O que conferir a cada publicação (máximo 5)

1. **O SHA bate?** O SHA que você vai aprovar no GitHub é o mesmo que foi testado na HML (compare os primeiros 7 caracteres, que aparecem no resumo da execução).
2. **Banco em ordem?** Se há mudança de banco: backup do dia feito, migration já aplicada na HML sem erro, e o seu "sim" dado.
3. **Caminho de volta anotado?** Copie o SHA que está hoje na linha `image:` do Coolify antes de trocar.
4. **Momento e lugar certos?** Horário calmo da loja, e mexer **somente** no serviço "Kaza Pet Comercial - 78a80a8".
5. **Depois de subir:** abrir `app.kazapetcare.com.br/healthz` (deve mostrar "ok"), entrar no sistema e abrir a Agenda. Se algo estiver estranho, voltar o SHA anotado e me chamar.

---

## 7. O que o dono precisa fazer manualmente

**Já concluído (não precisa fazer nada):**
- ✅ Required reviewers ligado, sem bypass de administrador.
- ✅ Branch `homologacao` criada e enviada, idêntica à `producao`.
- ✅ HML trocada para a branch `homologacao` no Coolify (deploy com Success em 07/12/2026).
- ✅ Deploy automático da HML funcionando (webhook).
- ✅ Branch `agenda-guardada` criada e enviada.
- ✅ Branches `docs/roteiro-publicacao` e `docs/modo-autonomo` enviadas.

**O que ainda falta:**

1. **Conferir a HML** (se ainda não foi feito): abrir `hml.kazapetcare.com.br/healthz` (deve mostrar "ok"), entrar no sistema e abrir a Agenda.
2. **Decidir** se quer que o Claude Code **mude uma linha** de `.github/workflows/validar-imagens.yml`, para a validação automática também rodar em pull requests para a `homologacao` (hoje ela só dispara para a branch antiga `integracao/…`). Isso é uma alteração de arquivo, então só com o seu "ok", e depois passaria pelo fluxo normal.
3. **Responder** as perguntas abertas do roteiro que ainda faltam: P6, P7, P8, P12, P14 e P15.
4. **Levar estes documentos para a `producao`/`homologacao`** (hoje estão só nas branches `docs/…`): é opcional e só quando você pedir.
