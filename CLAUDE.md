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

**Modo autônomo (proposta, ainda não ativa por inteiro):** o fluxo proposto (branch de trabalho → branch `homologacao` → `producao`, sempre o mesmo SHA testado na HML) está em `documentos/MODO-AUTONOMO.md`. Enquanto a HML não for migrada para a branch `homologacao`, vale o que está descrito logo abaixo.

**Decisões do dono (07/12/2026):**
- A HML **não** se atualiza sozinha: o dono **clica em Deploy** no Coolify (painel só por túnel, nunca público). O Claude Code **não** deve propor abrir o painel à internet nem configurar webhook do GitHub para o Coolify.
- A HML e a produção ficam **na mesma VPS**: builds da HML devem ser feitos **fora do horário de pico** da loja.
- O trabalho da Agenda que só existia na HML antiga está guardado na branch **`agenda-guardada`**. **Não levar para produção** sem o dono pedir.
- **Nada é enviado ao GitHub** até o dono dizer "sim" (ele só dará depois de ligar o "Required reviewers" do ambiente `publicacao-comercial`).

- **Testes (HML):** o Coolify (ambiente `homologacao`) monta o site a partir da branch `integracao/comercial-mensageria-hml-20261127`, usando `Dockerfile.hml`. Usa o Supabase `jgtctzqieyorhvqxjbpk`. O refazer automático ("Deploy on push") **não será usado**: o dono clica em Deploy na mão. Atenção: essa branch está bem atrás da produção, então testar nela ainda não é testar exatamente o que roda na loja.
- **Produção:** o workflow manual "Publicar imagem comercial" (GitHub Actions) exige o SHA completo do commit, roda testes e publica a imagem `ghcr.io/kazapet6/kaza-pet-manager/comercial:<SHA>` pelo ambiente `publicacao-comercial`. Usa o Supabase `fdnjhnzigveoypdkdwkq`. O workflow não mexe no Supabase nem no Coolify.
- **Trocar a versão no Coolify:** serviço "Kaza Pet Comercial - 78a80a8" → Edit Compose File → trocar o SHA na linha `image:` → Save → "Restart current version". Anotar o SHA anterior antes. **Não mexer** na aplicação "kaza-pet-manager:main-…" nem no serviço "KAZA PET - Natal 2026" (a investigar).
- **Banco e Edge Functions:** migrations ficam em `supabase/migrations/`. Na produção, quem aplica é o dono, no PowerShell dele (a senha nunca vai ao chat). Sempre HML primeiro e backup antes (`scripts/backup-producao-privado.ps1`). O comando `supabase` não está instalado: usar `npx --yes supabase@2.122.1`. O método exato dos scripts de migration está a confirmar.
- **Voltar atrás:** produção atual `f389003d6ba94e0bebb0b96d593aad4c4a00af2f`; versão de volta conhecida `59710b14f1296d86f19e84e33ea8d9dc55f49629` (perde o ajuste do tablet e o rótulo "+ Vender pacote"; ainda não testada). O banco não tem "desfazer": corrige-se para frente, com backup.
- **Não supor:** o que os arquivos não mostram (quem aprova no GitHub, o que já está aplicado em cada banco, como o workflow é disparado) deve ser perguntado ao dono, nunca assumido.
