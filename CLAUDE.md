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
