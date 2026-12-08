# Produção montada pelo Coolify (sem GitHub Actions)

Escrito em 08/12/2026, na branch local `docs/producao-coolify`.

## ✅ SITUAÇÃO ATUAL (08/12/2026): a migração foi CONCLUÍDA

Este documento nasceu como plano. **O plano foi executado com sucesso pelo dono em 08/12/2026.** O que vale hoje:

- **`app.kazapetcare.com.br` é atendido pelo recurso novo** "kaza-pet-manager:producao-ouagmacfti8890y0kicxbfut" (ambiente `production`), montado pelo Coolify a partir da branch **`producao`**, com **`/Dockerfile.production`**, porta 80, **Auto Deploy desligado** (só deploy manual).
- **Quem aprova a publicação é o clique do dono em "Deploy"** no Coolify. O GitHub Actions **não faz mais parte do caminho de produção** (conta com trava de cobrança).
- **O serviço antigo** "Kaza Pet Comercial - 78a80a8" está **parado**, guardado como plano de volta, com o domínio temporário `http://antigo.189.24.21.185.sslip.io`. Imagem de volta: `ghcr.io/kazapet6/kaza-pet-manager/comercial:f389003d6ba94e0bebb0b96d593aad4c4a00af2f`.
- **Conferido em produção pelo dono:** login, painel, Agenda com dados reais, menu "Mensageria" e `/healthz` = `ok`.

### Como voltar atrás agora (versão resumida)

1. No serviço antigo, **trocar o domínio** `http://antigo.189.24.21.185.sslip.io` de volta para `https://app.kazapetcare.com.br`.
2. No **recurso novo**, **remover** o domínio `app.kazapetcare.com.br`.
3. **Reiniciar os dois** e conferir `https://app.kazapetcare.com.br/healthz` (deve mostrar `ok`).

A seção 4 abaixo é o texto original do plano. O **estado atual acima prevalece** sobre ele (o serviço antigo hoje está parado e com domínio temporário).

### Como publicar uma versão nova daqui para frente

1. Código testado na HML (branch `homologacao`). Anotar o SHA testado.
2. Com o **"sim" do dono**, levar **o mesmo SHA** para a branch `producao`.
3. **O dono clica em "Deploy"** no recurso de produção do Coolify e confere no log que o commit é o esperado.
4. Banco: só com o **"sim" do dono**, sempre HML primeiro e backup antes.

O Claude Code **nunca** clica em Deploy, nunca liga o Auto Deploy, nunca mexe no Coolify e nunca envia nada à `producao` sem o "sim" do dono.

**Daqui para baixo, o texto é o plano original** (mantido como registro e como guia da volta atrás). Onde ele diz "será feito" ou "é só um plano", leia como já feito.

**Atualizado em 08/12/2026** com as respostas do dono (tabela abaixo).

## Decisões e respostas do dono (08/12/2026)

| Tema | Resposta |
|---|---|
| **P1, variáveis do menu de mensageria** | 🟢 `VITE_MENSAGERIA_PRODUCAO_LEITURA` = **`true`**. `VITE_MENSAGERIA_PRODUCAO_EMPRESA` = `805d7c9c-65be-4666-bc20-15ed35ff14c2`. `VITE_MENSAGERIA_PRODUCAO_UNIDADE` = `23fa02db-efc5-495c-aec4-1592b663c48d`. (São identificadores, não são senhas nem chaves.) |
| **P2, origem do código no Coolify** | 🟢 A HML usa o **GitHub App `kaza-pet-coolify`**. O recurso de produção usa **o mesmo**. |
| **P3, horário da troca do domínio** | 🟢 **Não há horário fixo.** O dono escolhe na hora, com a tela do Coolify aberta. **Uma parada de 2 a 6 minutos não é problema para a loja.** |
| **P4, portão de aprovação** | 🟢 **Confirmado:** o **clique do dono em "Deploy"** no Coolify, com **Auto Deploy desligado**, **substitui o "Approve" do GitHub** enquanto o GitHub Actions estiver bloqueado. O "sim" para mudar o banco real continua igual. |

**Por que:** o GitHub Actions está bloqueado por um problema de cobrança da conta. Então o workflow "Publicar imagem comercial" (que montava a imagem de produção) não está disponível. A HML já é montada pelo próprio Coolify, a partir do Git. O plano é fazer o mesmo na produção.

**Como ler:** ✅ = está nos arquivos (conferido). 🟢 = informado pelo dono. ⚠️ = não dá para saber só pelos arquivos (vira pergunta no fim). Os nomes dos botões e menus do Coolify abaixo **podem variar** conforme a versão. Eu não vejo as telas, então confira o nome na sua tela.

---

## 1. O plano

1. **Criar um recurso novo** no ambiente `production` do Coolify, do tipo "Application", montado da **branch `producao`** com o arquivo **`Dockerfile.production`**.
2. **Manter o serviço atual "Kaza Pet Comercial - 78a80a8" como plano de volta.** Ele continua rodando a imagem `ghcr.io/kazapet6/kaza-pet-manager/comercial:f389003d6ba94e0bebb0b96d593aad4c4a00af2f` (versão de produção de 04/12/2026).
3. **Testar o recurso novo num endereço temporário**, sem tirar o domínio do serviço atual.
4. **Só depois de testar**, passar o domínio `app.kazapetcare.com.br` do serviço antigo para o recurso novo, numa janela calma.

**O que "intacto" quer dizer aqui:** o serviço antigo **não é apagado, não é parado e a linha `image:` dele não é mexida**. A única coisa que muda nele, na hora da troca, é o campo do domínio (sai o `app.kazapetcare.com.br`). Para voltar atrás, basta devolver o domínio.

### O que o código da branch `producao` tem de diferente da versão rodando hoje

✅ A branch `producao` (commit `3728fbf`) é o `f389003` mais um único commit, o `CLAUDE.md`. O `Dockerfile.production`, o `Dockerfile.production.dockerignore`, o `deploy/comercial.nginx.conf` e o verificador de montagem são **idênticos**. Ou seja, o site montado pelo Coolify será **o mesmo código** que roda hoje.

### O que muda na forma de aprovar (✅ confirmado pelo dono em 08/12/2026)

- Antes, a regra fixa dizia que você aprova com o botão **"Approve"** do GitHub. Esse botão **faz parte do workflow bloqueado**. No caminho pelo Coolify, ele **não existe**.
- **Decisão confirmada:** o seu **portão de aprovação é o seu clique em "Deploy"** no recurso de produção do Coolify, **com o "Auto Deploy" desligado**. Nada sobe para a loja sem você clicar. O "sim" para mudar o banco real continua igual.
- **Consequência para o Claude Code:** ele **nunca** clica em Deploy, nunca liga o Auto Deploy e nunca mexe no Coolify. Quem clica é só você.
- ⚠️ **Detalhe importante:** quando você clicar em Deploy, o Coolify monta **a ponta da branch `producao` naquele momento**. Por isso, **ninguém deve enviar nada para a `producao` entre agora e o clique** (o Claude Code não fará isso sem o seu "sim"). No log do deploy, confira que o commit é o esperado.

### O que não será mexido

- O serviço "Kaza Pet Comercial - 78a80a8" (a não ser o campo do domínio, na hora da troca).
- A aplicação "kaza-pet-manager:main-…" e o serviço "KAZA PET - Natal 2026" (ainda a investigar).
- O worker do WhatsApp, as páginas legais e a HML.
- O Supabase (banco e funções). Esta troca **não mexe no banco**.

---

## 2. Variáveis e argumentos de montagem do `Dockerfile.production`

✅ Lido de `Dockerfile.production`, de `frontend/scripts/verificar-build-producao.mjs` e do código do site. **Nenhuma chave ou senha está escrita neste documento.**

O site é montado como arquivos fixos (Vite + nginx). Por isso estas variáveis são **de montagem**: o valor é gravado dentro do site na hora do build. **Não existe variável de execução.** No Coolify, marque cada uma como **disponível na montagem** ("Build Variable" / "Available at Buildtime"). Não precisam estar disponíveis na execução.

| Nome | Obrigatória? | Valor | De onde vem |
|---|---|---|---|
| `VITE_SUPABASE_URL` | **Sim.** O build **falha** se for diferente. | Exatamente `https://fdnjhnzigveoypdkdwkq.supabase.co` (é o endereço público do projeto de produção, não é segredo). | Valor fixo, está no próprio código (`verificar-build-producao.mjs`). |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | **Sim.** O build **falha** se não for uma chave pública válida. | A **chave pública** ("publishable key") do projeto de **produção**. O formato aceito é `sb_publishable_…`, ou a chave "anon" antiga do mesmo projeto. | **Painel do Supabase de produção → Project Settings → API Keys → "Publishable key".** É uma chave feita para ir dentro do site, mas **não cole no chat nem em arquivo**: digite direto no Coolify. **Nunca use** a chave "secret"/"service_role": o verificador a recusa. |
| `VITE_MENSAGERIA_PRODUCAO_LEITURA` | Tem padrão `false` no Dockerfile. **Defina explicitamente.** | 🟢 **`true`** (informado pelo dono). Precisa ser igual ao da imagem que roda hoje. Com `true`, aparece o menu de Mensageria para o administrador do WhatsApp e o bloco de consentimento no cadastro. | Resposta do dono (P1). Vem das Variáveis do GitHub usadas na montagem da imagem de 04/12. |
| `VITE_MENSAGERIA_PRODUCAO_EMPRESA` | Obrigatória quando `LEITURA=true`, pela regra do workflow antigo. | 🟢 `805d7c9c-65be-4666-bc20-15ed35ff14c2` (identificador, não é segredo). No código do site eu **não encontrei nenhum uso** dessa variável, mas repita o valor para a montagem ficar igual à da imagem atual. | Resposta do dono (P1). |
| `VITE_MENSAGERIA_PRODUCAO_UNIDADE` | Idem. | 🟢 `23fa02db-efc5-495c-aec4-1592b663c48d` (identificador, não é segredo). | Resposta do dono (P1). |

### O que **não** criar

✅ Estas quatro já são fixadas **dentro** do `Dockerfile.production` e **não devem** ser criadas no Coolify: `VITE_WHATSAPP_HML_ENABLED`, `VITE_WHATSAPP_HML_INTEGRADO`, `VITE_MENSAGERIA_HML_PUBLICAR_UI_ENABLED` e `VITE_MENSAGERIA_STUDIO_ENABLED` (todas `false`). Não use nenhuma variável de teste da HML.

### Uma trava útil

✅ **Se alguém copiar por engano a configuração da HML** (endereço do Supabase de testes), o build de produção **falha de propósito**, com a mensagem "A build comercial exige a URL canônica do Supabase de produção". Isso é bom: impede de montar produção apontando para o banco de testes.

### Outros dados da montagem no Coolify

| Campo | Valor |
|---|---|
| Tipo de recurso | Application |
| Branch | `producao` |
| Forma de montar (Build Pack) | **Dockerfile** |
| Pasta base (Base Directory) | `/` (a raiz do projeto, necessário porque a montagem usa pastas fora de `frontend/`) |
| Arquivo (Dockerfile Location) | `/Dockerfile.production` |
| Porta (Ports Exposes) | `80` |
| Verificação de saúde | caminho `/healthz`, porta 80 (o `Dockerfile.production` já traz uma) |
| Auto Deploy | **Desligado** |

---

## 3. Passo a passo no Coolify

Faça tudo pelo túnel, como hoje. **Parte A e B não mexem na loja** (só a montagem usa a máquina). **Parte C é a troca de verdade.**

### Parte A: criar e montar o recurso novo (sem risco para a loja)

1. **Antes de tudo**, abra o serviço atual "Kaza Pet Comercial - 78a80a8" e **tire um print** (ou anote) do campo **Domains** e da linha **`image:`** em "Edit Compose File". **Anote todos os domínios que aparecerem**, não só o `app.kazapetcare.com.br` (pode haver mais de um, por exemplo com `www`). Isso é o seu caminho de volta. **Não altere nada** nele. *(Cuidado ao compartilhar esse print comigo: o Compose pode ter variáveis. Se quiser me mostrar, descreva só os domínios.)*
2. No ambiente **`production`**, clique em **+ New** (novo recurso) → **Application**.
3. Escolha de onde vem o código: 🟢 **o GitHub App `kaza-pet-coolify`**, o mesmo que a HML usa. Repositório `kazapet6/kaza-pet-manager`, servidor **localhost**, branch **`producao`**.
4. Em **Build Pack**, escolha **Dockerfile**. **Base Directory:** `/`. **Dockerfile Location:** `/Dockerfile.production`.
5. **Nome:** `Kaza Pet Comercial (montado pelo Coolify)`. Assim ninguém confunde com o serviço antigo.
6. **Porta (Ports Exposes):** `80`.
7. **Domínio:** **não coloque** `app.kazapetcare.com.br` ainda. Deixe o endereço automático que o Coolify gera (o tipo `…sslip.io`). Esse é o seu **endereço temporário**.
8. Abra **Environment Variables** e crie as **5** variáveis da seção 2, **digitando os valores direto no Coolify**, marcadas como **disponíveis na montagem**: `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` (a chave você pega no painel do Supabase de produção e **digita só no Coolify**), `VITE_MENSAGERIA_PRODUCAO_LEITURA=true`, `VITE_MENSAGERIA_PRODUCAO_EMPRESA` e `VITE_MENSAGERIA_PRODUCAO_UNIDADE`. Não coloque nenhuma variável de teste da HML. Se a sua tela oferecer a opção **"Use Docker Build Secrets"**, **deixe desligada**: o `Dockerfile.production` lê as variáveis como argumentos de montagem.
9. Abra as configurações do recurso e **desligue o "Auto Deploy"** (pode aparecer como "Deploy on push" ou "Webhooks"). **Confira de novo que está desligado antes de seguir.** Se ficar ligado, qualquer envio para a `producao` refaria o site da loja sem o seu clique.
10. Ligue a **verificação de saúde** com caminho `/healthz`, porta `80`.
11. Escolha um **momento calmo** (o build usa processador e memória da mesma máquina da loja) e clique em **Deploy**. Acompanhe o **log**:
    - deve aparecer o commit `3728fbf`;
    - o passo `verificar-build-producao` deve passar (se falhar, é variável errada: corrija e refaça);
    - no fim, o status deve ficar **Running** e saudável ("healthy").

### Parte B: testar no endereço temporário (a loja continua no site antigo)

12. Abra o endereço temporário e acrescente `/healthz`. Deve aparecer **`ok`**.
13. Abra a página inicial. Entre com o seu usuário. **Atenção:** este teste usa o **banco real de produção**, então **só olhe**. **Não salve, não venda, não conclua** nada.
14. **É esperado que algumas ações falhem neste endereço.** As funções do servidor só aceitam pedidos vindos de `https://app.kazapetcare.com.br` (✅ lista em `supabase/functions/_shared/cors.ts`). Isso **não é erro do site novo**. Significa que o teste no endereço temporário é **parcial** (carrega, entra, mostra dados). A prova completa só acontece depois da troca do domínio (passo 20).
15. Compare o site novo com o atual, lado a lado: o menu, a Agenda em cards e o menu de Mensageria (aparece ou não aparece nos dois do mesmo jeito?).

### Parte C: trocar o domínio (janela combinada)

**Horário:** 🟢 **Não há horário fixo.** Você escolhe **na hora, com a tela do Coolify aberta.** Só cuide de reservar **cerca de 30 minutos livres**, sem fazer mais nada no Coolify, e de ter o print do passo 1 à mão. Se a agenda estiver no meio de um atendimento importante, espere um pouco; fora isso, não há restrição.

**Tempo esperado fora do ar:** **de 2 a 6 minutos** (estimativa). 🟢 **O dono informou que uma parada dessa duração não é problema para a loja.** A razão do tempo: o domínio sai de um recurso e entra no outro, e o Coolify precisa reiniciar os dois. ⚠️ É uma estimativa, não dá para saber só pelos arquivos. Na primeira vez, **anote o tempo real**. Se passar de **10 minutos** sem o site responder, **volte atrás** (seção 4) em vez de insistir.

16. Revise a **seção 5** deste documento. Se algum item não estiver conferido, **não troque**.
17. **Serviço antigo** "Kaza Pet Comercial - 78a80a8": no campo **Domains**, **apague** `app.kazapetcare.com.br` (e qualquer outro domínio da loja que esteja nesse campo, conforme o seu print), clique em **Save** e depois em **"Restart current version"** (ou o botão equivalente que aplica a mudança). **A loja fica fora do ar a partir daqui.**
18. **Recurso novo:** no campo **Domains**, coloque `https://app.kazapetcare.com.br`, clique em **Save** e depois em **Deploy** (ou **Restart/Redeploy**, o que a sua tela oferecer para aplicar o domínio). O build deve ser mais rápido, porque aproveita o cache da montagem anterior.
19. Espere o status ficar **Running** e saudável. Abra `https://app.kazapetcare.com.br/healthz`: deve mostrar **`ok`**. Se o navegador mostrar a versão antiga do site, atualize com **Ctrl+F5**.
20. **Prova completa (curta, sem alterar dados):** entre no sistema, abra a Agenda do dia e abra o **Novo agendamento** até aparecer um **preço simulado** (isso chama uma função do servidor, só para ler e calcular). Se aparecer, as funções estão respondendo para o domínio novo. **Não faça venda de teste.**
21. **Observe por cerca de 15 minutos.** Peça a quem usa a agenda para avisar se algo estranho aparecer.
22. **Deixe o serviço antigo rodando, sem domínio**, por pelo menos **7 dias** (sugestão). Não apague.

---

## 4. Voltar atrás

**Se o problema aparecer antes do passo 17** (durante a montagem ou o teste temporário): **não precisa voltar nada.** O serviço antigo segue no ar, com o domínio. Pare ou ignore o recurso novo.

**Se o problema aparecer depois da troca do domínio** (a partir do passo 17):

1. No **recurso novo**, **apague** `app.kazapetcare.com.br` do campo **Domains**, **Save**, e reinicie/redeploy para aplicar.
2. No **serviço antigo** "Kaza Pet Comercial - 78a80a8", no campo **Domains**, **coloque de volta** `https://app.kazapetcare.com.br` (igual ao seu print do passo 1), **Save** e **"Restart current version"**.
3. Abra `https://app.kazapetcare.com.br/healthz` (deve mostrar `ok`) e entre no sistema.
4. **Tempo previsto:** o mesmo da troca (2 a 6 minutos, a confirmar).

**Se a linha `image:` do serviço antigo tiver sido alterada por engano**, ela deve estar exatamente assim:

```
ghcr.io/kazapet6/kaza-pet-manager/comercial:f389003d6ba94e0bebb0b96d593aad4c4a00af2f
```

**Voltar o site não apaga dados da loja.** Esta troca não mexe no banco.

**Segundo nível de volta:** a versão `59710b14f1296d86f19e84e33ea8d9dc55f49629` (veja `ROTEIRO-DE-PUBLICACAO.md`, seção 4.1). Só se o serviço antigo também tiver problema.

---

## 5. Riscos e o que conferir antes de trocar o domínio (máximo 7)

| # | Risco | O que conferir antes de trocar |
|---|---|---|
| 1 | **Variáveis diferentes da imagem atual** (principalmente `VITE_MENSAGERIA_PRODUCAO_LEITURA`, que é `true`) mudam o que aparece na tela, sem erro nenhum. | Conferiu, no recurso novo, as 5 variáveis (`LEITURA=true` e os dois identificadores). O menu de Mensageria aparece **igual** no site novo (endereço temporário) e no site atual, para o mesmo usuário administrador. |
| 2 | **Auto Deploy ligado por engano**: qualquer envio para a branch `producao` refaria a loja sem o seu clique. | Na tela do recurso novo, o Auto Deploy está **desligado**. Confira de novo logo antes do passo 17. |
| 3 | **Teste temporário incompleto**: as funções do servidor recusam o endereço temporário, então os fluxos principais (agendar, vender, concluir) **não foram testados** antes da troca. | Entendeu que a prova completa só vem depois da troca, e tem o **caminho de volta pronto** (print do passo 1 em mãos). |
| 4 | **Build pesado na mesma máquina da loja** pode deixar o sistema lento. | O build e o teste da Parte A/B foram feitos **fora do horário de pico**, e o log terminou sem erro de memória. |
| 5 | **Tempo fora do ar maior que o previsto**, ou erro ao trocar o domínio (inclusive esquecer um segundo domínio no serviço antigo). | 30 minutos livres, o print de **todos** os domínios do serviço antigo, e a regra: **passou de 10 minutos, volta atrás.** |
| 6 | **Mexer no recurso errado** ("main-…", "Natal 2026", HML, worker) ou em outra configuração do serviço antigo. | Só tocar nos **dois** recursos: o antigo (somente o campo do domínio) e o novo. |
| 7 | **Montar uma versão diferente da esperada.** | No log do deploy aparece o commit **`3728fbf`** (código igual ao `f389003`), e o `/healthz` do temporário mostra `ok`. |

---

## 6. Perguntas

**Respondidas em 08/12/2026:** P1 (variáveis de mensageria), P2 (GitHub App `kaza-pet-coolify`), P3 (sem horário fixo, parada de 2 a 6 minutos aceita) e P4 (o clique em Deploy substitui o "Approve"). Os valores estão nas tabelas acima.

**O que falta antes de começar (o passo 1 em si não depende de nada disto):**

1. **Chave pública do Supabase de produção** à mão (painel do Supabase de produção → Project Settings → API Keys → "Publishable key"), para digitar no Coolify no passo 8. Só é preciso a partir do passo 8.
2. **Ninguém envia nada para a branch `producao`** entre agora e o seu clique em Deploy. O Claude Code não fará isso sem o seu "sim".
3. **Domínios do serviço antigo:** o passo 1 é justamente descobrir se há **mais de um** (por exemplo com `www`). Se houver, me avise antes da Parte C.
4. **Se a sua tela do Coolify for diferente** do que descrevi (os nomes dos botões variam por versão), descreva o que aparece, **sem mostrar variáveis nem chaves**, e eu ajusto o passo.
