# Kaza Pet Manager — Regras de trabalho

O dono do projeto **não é programador**. Estas regras valem para toda conversa neste projeto.

## Como conversar

- Falar sempre em **português simples**, sem termos técnicos desnecessários.
- **Explicar o que vai fazer antes de fazer.**
- Fazer **uma mudança por vez**, com uma explicação curta do que mudou e de como foi testado.

## Autorização (sempre antes de agir)

- Pedir autorização do dono **antes de qualquer mudança no código**.
- Pedir autorização **antes de qualquer comando que altere o banco, o GitHub ou a hospedagem**.
- **Nunca** mexer no banco de produção nem publicar em produção sem o dono dizer **"sim"** claramente.
- Sempre **testar primeiro no ambiente de testes** (hml.kazapetcare.com.br).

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

- **Testes (HML):** o Coolify monta o site a partir de uma branch do Git, usando `Dockerfile.hml`. Usa o Supabase `jgtctzqieyorhvqxjbpk`.
- **Produção:** o workflow manual "Publicar imagem comercial" (GitHub Actions) exige o SHA completo do commit, roda testes e publica a imagem `ghcr.io/kazapet6/kaza-pet-manager/comercial:<SHA>` pelo ambiente `publicacao-comercial`. Usa o Supabase `fdnjhnzigveoypdkdwkq`. O workflow não mexe no Supabase nem no Coolify.
- **Banco e Edge Functions:** migrations ficam em `supabase/migrations/`. Na produção, quem aplica é o dono, no PowerShell dele (a senha nunca vai ao chat). Sempre HML primeiro e backup antes (`scripts/backup-producao-privado.ps1`).
- **Voltar atrás:** o site volta apontando o Coolify para a imagem anterior (anotar o SHA em uso antes de cada publicação). O banco não tem "desfazer": corrige-se para frente, com backup.
- **Não supor:** o que os arquivos não mostram (como o Coolify é acionado, quem aprova no GitHub, o que já está aplicado em cada banco) deve ser perguntado ao dono, nunca assumido.
