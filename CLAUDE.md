# Kaza Pet Manager — Regras de trabalho

O dono do projeto **não é programador**. Estas regras valem para toda conversa neste projeto.

## Como conversar

- Falar sempre em **português simples**, sem termos técnicos desnecessários.
- **Explicar o que vai fazer antes de fazer.**
- Fazer **uma mudança por vez**, com uma explicação curta do que mudou e de como foi testado.

## Autorização

### O que o Claude Code faz sem pedir (dia a dia)

- Ler arquivos, alterar código **somente em branch de trabalho** (nunca direto na `producao` nem na `main`), rodar build, lint e testes, e fazer commits e branches **só no computador do dono**.
- As permissões estão em `.claude/settings.json`. Se um comando não estiver liberado lá, o Claude Code pergunta.

### O que o Claude Code sempre pede antes de fazer

- `git push` (enviar ao GitHub), qualquer comando de banco (`psql`, `supabase`), `docker`, `gh`, chamadas ao Coolify, e **apagar arquivos**.
- Qualquer comando que altere o banco, o GitHub ou a hospedagem.
- Sempre **testar primeiro no ambiente de testes** (hml.kazapetcare.com.br).

### REGRA FIXA da produção (não muda, não se negocia)

O dono aprova a produção **somente em dois pontos**:

1. O botão **"Approve"** do ambiente `publicacao-comercial` no GitHub.
2. O **"sim"** claro do dono para **mudar o banco real** (produção).

Fora desses dois pontos, o Claude Code **nunca** publica nem altera a produção. Também **nunca** aprova nada no lugar do dono, **nunca** troca a imagem no Coolify de produção (o dono faz) e **nunca** mexe no banco de produção sem o "sim". Se houver dúvida se algo é produção, tratar como produção e perguntar.

## Segurança

- **Nunca pedir nem escrever senhas ou chaves no chat**, e **nunca salvá-las no código**.

## Banco de dados

- Mudanças do banco entram como **arquivos de migration versionados no Git**, nunca só no painel.

## Quem altera o código

- O **Claude Code é o único** que altera o código.
- O **Codex não será mais usado** neste projeto.

## Fatos do sistema

- **Produção:** app.kazapetcare.com.br
- **Testes (homologação):** hml.kazapetcare.com.br
- **Banco de dados:** Supabase
- **Hospedagem:** Coolify, com imagem publicada em `ghcr.io/kazapet6/kaza-pet-manager/comercial`
- **Versão em produção hoje:** commit `f389003` (04/12/2026)
- O sistema **já está em uso real na loja, com clientes reais**. Qualquer erro afeta o dia a dia da loja.

## Roteiro de publicação (resumo)

O roteiro completo, com as perguntas ainda sem resposta, está em `documentos/ROTEIRO-DE-PUBLICACAO.md`. Leia-o antes de qualquer publicação.

**Modo autônomo (em uso):** o fluxo (branch de trabalho → branch `homologacao` → `producao`, sempre o mesmo SHA testado na HML) está em `documentos/MODO-AUTONOMO.md`.

**Situação e decisões do dono (atualizado em 08/12/2026):**
- **Concluído:** "Required reviewers" ligado, **sem bypass de administrador**, no ambiente `publicacao-comercial`; branch `homologacao` criada (idêntica à `producao`, commit `3728fbf`); HML trocada para essa branch no Coolify.
- A HML **se atualiza sozinha**: cada envio para a branch `homologacao` dispara um deploy por webhook (confirmado no histórico do Coolify). Não há nada novo a configurar. O painel do Coolify continua só por túnel; **não propor** abri-lo à internet.
- A HML e a produção ficam **na mesma VPS**: como cada envio para a `homologacao` dispara um build, **enviar código para a `homologacao` fora do horário de pico** da loja.
- O trabalho da Agenda que só existia na HML antiga está guardado na branch **`agenda-guardada`**. **Não levar para produção** sem o dono pedir.
- `git push` continua pedindo permissão do dono a cada envio.

- **Testes (HML):** o Coolify (ambiente `homologacao`) monta o site a partir da branch **`homologacao`**, usando `Dockerfile.hml`, e se atualiza sozinho (webhook). Usa o Supabase `jgtctzqieyorhvqxjbpk`. Como a `homologacao` parte idêntica à `producao`, testar nela é testar o código que roda na loja. O **banco** da HML pode estar diferente do de produção (a conferir). A branch antiga `integracao/comercial-mensageria-hml-20261127` continua guardada no GitHub, sem uso. Pendência: a validação automática de pull requests (`.github/workflows/validar-imagens.yml`) ainda aponta para essa branch antiga.
- **Produção:** o workflow manual "Publicar imagem comercial" (GitHub Actions) exige o SHA completo do commit, roda testes e publica a imagem `ghcr.io/kazapet6/kaza-pet-manager/comercial:<SHA>` pelo ambiente `publicacao-comercial`. Usa o Supabase `fdnjhnzigveoypdkdwkq`. O workflow não mexe no Supabase nem no Coolify.
- **GitHub Actions bloqueado (cobrança da conta):** o workflow acima **não está disponível por enquanto**. O plano é montar a produção **pelo próprio Coolify**: um **recurso novo** no ambiente `production`, da branch `producao`, com `Dockerfile.production`, **Auto Deploy desligado**, testado num endereço temporário e só depois recebendo o domínio `app.kazapetcare.com.br`. O serviço atual "Kaza Pet Comercial - 78a80a8" fica intacto como plano de volta (só o campo do domínio muda na hora da troca). Detalhes, variáveis de montagem, passo a passo e volta atrás: `documentos/PRODUCAO-PELO-COOLIFY.md`. **É só um plano: nada foi feito no Coolify.**
- **Portão de aprovação enquanto o GitHub Actions estiver bloqueado (confirmado pelo dono em 08/12/2026):** nesse caminho não existe o "Approve" do GitHub. Quem aprova é o **clique do dono em "Deploy"** no recurso de produção do Coolify, com o **Auto Deploy sempre desligado**. O "sim" para mudar o banco real continua igual. O Claude Code **nunca** clica em Deploy, **nunca** liga o Auto Deploy, **nunca** mexe no Coolify e **nunca** envia nada para a branch `producao` sem o "sim" do dono (o Coolify monta a ponta dessa branch no momento do clique).
- **Dados da montagem de produção pelo Coolify:** origem do código = GitHub App `kaza-pet-coolify` (o mesmo da HML). Variáveis de montagem: `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` (o dono digita direto no Coolify, nunca no chat), `VITE_MENSAGERIA_PRODUCAO_LEITURA=true`, `VITE_MENSAGERIA_PRODUCAO_EMPRESA` e `VITE_MENSAGERIA_PRODUCAO_UNIDADE` (valores no documento). A troca do domínio não tem horário fixo; o dono escolhe na hora, e uma parada de 2 a 6 minutos é aceita.
- **Trocar a versão no Coolify:** serviço "Kaza Pet Comercial - 78a80a8" → Edit Compose File → trocar o SHA na linha `image:` → Save → "Restart current version". Anotar o SHA anterior antes. **Não mexer** na aplicação "kaza-pet-manager:main-…" nem no serviço "KAZA PET - Natal 2026" (a investigar).
- **Banco e Edge Functions:** migrations ficam em `supabase/migrations/`. Na produção, quem aplica é o dono, no PowerShell dele (a senha nunca vai ao chat). Sempre HML primeiro e backup antes (`scripts/backup-producao-privado.ps1`). O comando `supabase` não está instalado: usar `npx --yes supabase@2.122.1`. O método exato dos scripts de migration está a confirmar.
- **Voltar atrás:** produção atual `f389003d6ba94e0bebb0b96d593aad4c4a00af2f`; versão de volta conhecida `59710b14f1296d86f19e84e33ea8d9dc55f49629` (perde o ajuste do tablet e o rótulo "+ Vender pacote"; ainda não testada). O banco não tem "desfazer": corrige-se para frente, com backup.
- **Não supor:** o que os arquivos não mostram (quem aprova no GitHub, o que já está aplicado em cada banco, como o workflow é disparado) deve ser perguntado ao dono, nunca assumido.
