# Modo autônomo — proposta (nada disto está ativo ainda no GitHub, no Coolify ou no Supabase)

Escrito em 07/12/2026, na branch local `docs/modo-autonomo`. É uma **proposta**: o dono ainda precisa revisar e fazer alguns passos manuais (seção 7).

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
4. **Pede 1 permissão** para enviar a branch ao GitHub (`git push`), e depois outra para juntá-la na `homologacao`. Quando isso é enviado, a HML se atualiza (seção 3). *(É a "pergunta" do dia a dia; ver nota abaixo.)*
5. **O dono testa na HML** (hml.kazapetcare.com.br) e diz se está bom.
6. **Se tem mudança de banco:** o arquivo de migration vai junto no Git. Aplicar na HML primeiro. Na produção, só com o "sim" do dono (regra fixa, seção 4).
7. **Aprovado na HML:** a `producao` é avançada **para o mesmo commit (SHA) que foi testado**. Assim, o que vai para a loja é exatamente o que foi visto na HML.
8. **Publicação:** o workflow "Publicar imagem comercial" roda com esse SHA, o dono dá o **"Approve"** no GitHub, e o dono troca a linha `image:` no Coolify (roteiro, seção 2.2).

> **Nota sobre o push:** você pediu que `git push` continue perguntando. Então cada envio ao GitHub gera uma pergunta. Se isso incomodar, uma regra **limitada** (`git push origin homologacao`, liberando só a HML) é segura, porque a HML não afeta a loja. Não ativei isso; fica como sugestão para você decidir.

### 2.3 Como migrar a HML com segurança (da branch antiga para a `homologacao`)

Hoje a HML segue `integracao/comercial-mensageria-hml-20261127`. Conferi no Git:

- Essa branch está **63 commits atrás da produção**. A HML hoje **não é** um teste fiel da loja.
- Ela tem **9 commits que a produção não tem** (editar tutor sem sair do agendamento, vender contrato pela Agenda, correções de duplo envio, testes, e um commit vazio de teste do webhook). O 10º commit dos "10" (cadastro rápido) a produção já tem.
- O `Dockerfile.hml` é **idêntico** nas duas, então a nova branch monta do mesmo jeito.

**🔎 Decisão do dono (D1):** esses 9 commits são trabalho que ainda vai para produção, ou podem ser descartados? Nada será apagado: a branch antiga continua existindo no GitHub. Se forem úteis, eu os trago para a `homologacao` como **a primeira mudança em teste** (e então eles passam pelo fluxo normal).

**Passo a passo seguro:**

1. **Criar** a branch `homologacao` a partir da `producao`. (Precisa de 1 "sim" para enviar ao GitHub.)
2. **Não apagar nem mudar** a branch antiga. Ela vira o "caminho de volta".
3. No Coolify, ambiente `homologacao`, aplicativo da HML → campo da **branch**: trocar para `homologacao` → **Save** → **Deploy**. *(Feito pelo dono; eu não mexo no Coolify.)*
4. Conferir `https://hml.kazapetcare.com.br/healthz` (deve mostrar "ok"), entrar no sistema e abrir a Agenda.
5. **Se algo der errado:** voltar o campo da branch para `integracao/comercial-mensageria-hml-20261127` e fazer Deploy. A HML volta ao que era. Nada se perde.

**⚠️ Atenção no passo 4:** o código da `producao` é mais novo que o **banco da HML**. Se o banco da HML não tiver as migrations mais recentes (por exemplo a de pacotes de 04/12), algumas telas ou funções podem falhar **na HML**. Isso não afeta a loja. Mas é preciso comparar o banco da HML com o da produção **antes** de confiar na HML (pergunta P9 do roteiro, ainda sem resposta para a HML).

### 2.4 Quanto custa

**R$ 0 a mais.** Todos os itens abaixo já existem ou são gratuitos:

- Criar branches no GitHub: grátis.
- Coolify: roda na sua VPS, que você já paga. Não tem mensalidade extra.
- Banco da HML: o projeto de testes no Supabase que já existe.
- Testes e build: rodam no seu computador (e, na publicação, nos servidores gratuitos do GitHub Actions, como hoje).

**Único "custo" escondido:** cada build da HML usa **processador e memória da VPS**. Se a HML e a produção estiverem na **mesma VPS** (provável, mas a confirmar), um build pode deixar a loja um pouco mais lenta por alguns minutos. Prefira atualizar a HML fora do horário de pico.

---

## 3. Atualização automática da HML (sem abrir túnel)

**O problema:** hoje o Coolify só abre por túnel, então o GitHub não consegue avisá-lo de que chegou código novo.

> 🔎 Existe na HML antiga um commit vazio chamado "Valida deploy por webhook na homologação sem alterar arquivos" (`b1ecd1e`). Parece que isso já foi tentado. **Qual foi o resultado?** (Pergunta P2, "a testar".)

### Opção A: o GitHub avisa o Coolify diretamente (webhook) — **recomendada**

- **Como funciona:** a cada envio na `homologacao`, o GitHub chama um endereço do Coolify, e o Coolify refaz a HML sozinho. É o recurso "Deploy on push (webhooks)" que você já viu no Coolify.
- **O que precisa:** que o Coolify tenha um **endereço público com HTTPS** (por exemplo `coolify.kazapetcare.com.br`), para o GitHub conseguir chamar. Você não precisa abrir túnel para isso.
- **Custo:** grátis (o próprio Coolify emite o certificado HTTPS).
- **Passo a passo (nomes de botões podem variar um pouco; confirme na tela):**
  1. Criar o registro de DNS `coolify.kazapetcare.com.br` apontando para o IP da VPS.
  2. No Coolify: **Settings → Configuration → Instance's Domain** → colocar `https://coolify.kazapetcare.com.br` → Save.
  3. No aplicativo da HML, abrir **Webhooks** → copiar o endereço do GitHub e **criar um "segredo"** (uma senha longa inventada por você, digitada só no Coolify e no GitHub, **nunca no chat**).
  4. No GitHub: **Settings → Webhooks → Add webhook** → colar o endereço e o segredo, tipo `application/json`, **somente o evento "push"**.
  5. Testar: eu envio uma mudança pequena para a `homologacao` e conferimos o GitHub (**Recent Deliveries** deve ficar verde) e o Coolify (um novo deploy aparece).
- **Contras:** a **tela de login do Coolify fica visível na internet.** Para compensar: ativar **verificação em duas etapas** na conta do Coolify, usar senha forte e única. É a mesma máquina da produção, então essa proteção importa.
- **Boa notícia:** o webhook só refaz o aplicativo cuja **branch configurada** seja a que recebeu código. Enviar código para a `producao` **não** refaz a HML, e a produção usa imagem pronta (não monta a partir do Git), então não é afetada.

### Opção B: o servidor "puxa" a novidade (Watchtower) — alternativa

- **Como funciona:** o GitHub monta a imagem da HML e a guarda no GHCR, e um programa pequeno (Watchtower) na VPS **pergunta de tempos em tempos** se há versão nova e reinicia a HML.
- **Vantagem:** o painel do Coolify **não precisa ficar público**.
- **Contras:** é **bem mais complicado** para quem não é programador: exige um workflow novo de montagem da HML, converter a HML no Coolify de "montar do Git" para "usar imagem", e um programa extra com acesso ao Docker da VPS (que também precisa de cuidado de segurança).
- **Custo:** grátis.

### Recomendação

**Opção A.** É a mais simples e bem menos peças soltas. O preço é dar um endereço público ao Coolify; compense com verificação em duas etapas. Se você **não** quiser expor o painel de jeito nenhum, a alternativa realista é a "Opção 0": **continuar clicando em Deploy** (1 clique), que também é grátis e totalmente segura. A Opção B só vale se você quiser evitar os dois.

---

## 4. Produção: regra fixa de aprovação (também no CLAUDE.md)

O dono aprova **somente em dois pontos**:

1. O botão **"Approve"** do ambiente `publicacao-comercial` no GitHub.
2. O **"sim"** claro para **mudar o banco real** (produção).

Fora desses dois pontos, o Claude Code **nunca** publica nem altera produção, e **nunca aprova nada no lugar do dono**. A troca da linha `image:` no Coolify de produção é feita pelo dono.

**🚨 Ponto crítico a conferir no GitHub (P5):** o botão "Approve" só existe se o ambiente `publicacao-comercial` estiver configurado com **"Required reviewers"** (revisores obrigatórios) incluindo você. **Isso não aparece em nenhum arquivo do projeto.** Se não estiver ligado, o workflow publicaria a imagem **sem pedir aprovação**, e a sua proteção principal não existiria. Veja o passo 2 da seção 7.

---

## 5. O que ainda pode dar errado (máximo 5)

1. **A HML não é igual à produção.** O banco e as funções da HML podem ser diferentes dos de produção. Passar na HML não garante que funciona na loja.
2. **O banco não tem "desfazer".** Uma mudança de banco errada afeta a loja. O backup só recupera até a hora em que foi feito (e não se sabe se há backup automático no Supabase: P12).
3. **Erro humano ao trocar o SHA no Coolify**, ou aprovar o "Approve" sem conferir que o SHA é o testado.
4. **Os testes automáticos não pegam tudo.** Eles não testam o banco real nem as telas no tablet. "Build passou" não significa "está funcionando".
5. **Tudo numa máquina só.** Builds e atualizações da HML dividem a VPS com a produção; e existem itens no Coolify que ainda não entendemos ("kaza-pet-manager:main-…" e "KAZA PET - Natal 2026") e que não devem ser mexidos sem querer. Se a Opção A for usada, o painel do Coolify passa a ficar exposto à internet.

## 6. O que conferir a cada publicação (máximo 5)

1. **O SHA bate?** O SHA que você vai aprovar no GitHub é o mesmo que foi testado na HML (compare os primeiros 7 caracteres, que aparecem no resumo da execução).
2. **Banco em ordem?** Se há mudança de banco: backup do dia feito, migration já aplicada na HML sem erro, e o seu "sim" dado.
3. **Caminho de volta anotado?** Copie o SHA que está hoje na linha `image:` do Coolify antes de trocar.
4. **Momento e lugar certos?** Horário calmo da loja, e mexer **somente** no serviço "Kaza Pet Comercial - 78a80a8".
5. **Depois de subir:** abrir `app.kazapetcare.com.br/healthz` (deve mostrar "ok"), entrar no sistema e abrir a Agenda. Se algo estiver estranho, voltar o SHA anotado e me chamar.

---

## 7. O que o dono precisa fazer manualmente

1. **Revisar** `.claude/settings.json`, este documento e o `CLAUDE.md`, e me dizer "ok" ou o que ajustar. Depois posso enviar as branches ao GitHub, com um "sim" seu.
2. **No GitHub:** repositório → **Settings → Environments → `publicacao-comercial`** → conferir se **"Required reviewers"** está ligado com você marcado. Se não estiver, ligar. (Isto é o "Approve" da regra fixa.)
3. **Decidir D1:** o que fazer com os 9 commits que só existem na HML antiga (trazer para testar, ou deixar de lado).
4. **Decidir a atualização automática:** Opção A (webhook, com endereço público e verificação em duas etapas), ou continuar clicando em Deploy.
5. **Depois que a branch `homologacao` existir no GitHub:** no Coolify, ambiente `homologacao`, aplicativo da HML → campo **Branch** → trocar para `homologacao` → **Save** → **Deploy**. Conferir `hml.kazapetcare.com.br/healthz`.
6. **Confirmar** se a HML e a produção ficam na **mesma VPS** (para decidir o horário dos builds).
7. **Responder** as perguntas abertas do roteiro que ainda faltam (P3, P5, P6, P7, P8, P12, P14, P15).
