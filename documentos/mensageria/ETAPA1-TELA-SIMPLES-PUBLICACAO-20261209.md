# Mensageria — Etapa 1 (tela simples, SOMENTE LEITURA): publicação

Data: 09/12/2026. Branch: `feature/mensageria-tela-simples`. Produção hoje: `3728fbf`.

## O que muda para o usuário
- Mensageria com 2 telas: **Mensagens** (cartões com prévia) e **Histórico** (tipo, primeiro nome do tutor, pet, data, estado).
- **Somente leitura:** chaves ligar/desligar e "Salvar texto" ficam travadas. Nada grava; nenhum cliente é afetado.
- "Solicitação de confirmação" mostra o texto fixo (do Git) com Confirmar/Remarcar, sem botão Editar.
- Aviso de aprovação: "texto antigo continua sendo enviado" só quando há versão antiga em uso.
- **Engrenagem (Avançado) mantida**, só para administrador (mesma regra de acesso de hoje): Automações, Confirmações, Integrações (vincular modelo, ativar regra, "Atualizar estado na Meta").

## Garantias conferidas
- Etapa 2 desligada: `VITE_MENSAGERIA_ETAPA2` não existe no `Dockerfile.production` (padrão = somente leitura).
- Sem migration, sem função de borda, sem mudança de banco. Só `frontend/src/mensageria` e `frontend/package.json`.
- Página de teste local (`leitura-producao.html`, `leituraProducao.tsx`) e a prévia com dados de mentira NÃO fazem parte do commit.
- Build, tsc e testes (histórico, chaves, estado do texto, prévia, confirmação fixa, test:mensageria) passam.

## Voltar atrás
Redeploy do commit anterior de produção: `3728fbf` (ou serviço antigo parado, mantido como reserva).

## Pendente (Etapa 2, só com "sim" do dono)
Build com `VITE_MENSAGERIA_ETAPA2=true`: chaves e Salvar texto com janela de confirmação.
