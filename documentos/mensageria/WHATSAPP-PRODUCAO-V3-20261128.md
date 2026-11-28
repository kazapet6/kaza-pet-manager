# Candidata WhatsApp v3 — 28/11/2026

## Implementação

- A cobrança usa o valor final e os recebimentos de avulsos concluídos. Para pacotes, usa a RPC financeira do ciclo e o vínculo atual do crédito. Ciclos processados pela rotina de pacote continuam sujeitos à política comercial de pagamento integral. Situações parciais de pacote sem valor de quitação verificável são excluídas.
- A obrigação é identificada por atendimento ou ciclo. A ocorrência tem chave única. A janela e a periodicidade são administradas por unidade. A data utilizada é a referência do atendimento ou a âncora do ciclo. Não se atribuiu vencimento contratual a nenhum registro.
- A Edge verifica aprovação, categoria, idioma e corpo do template na Meta. Imediatamente antes do POST, lê o saldo no banco sob o lock compatível com o recebimento. Quitação já registrada suprime o POST e encerra a ocorrência. A transação de leitura encerra antes da rede. Uma quitação que faça commit entre a leitura e o POST ainda é possível em um sistema distribuído. Esse intervalo e a política operacional precisam de aceite e teste de concorrência antes de habilitar o piloto.
- O editor da Central permite criar e salvar o rascunho de cobrança por unidade, montar prévia com valores informados e publicar uma versão imutável usando revisão otimista. Publicar desativa a regra até confirmação explícita em novo salvamento. Templates adicionais, editor genérico para comunicações fora da cobrança e vencimentos contratuais não estão nesta revisão.
- A Central exibe fila, tentativas, status da Meta, cobranças, auditoria e reprocessamento de status correlacionável. A RPC verifica papel interno, autorização WhatsApp e acesso atual à unidade. Nenhum conteúdo confidencial do webhook é retornado. O resultado incerto continua sob reconciliação por evento assinado, sem botão de reenvio.
- Lembretes suportam confirmação, véspera, mesmo dia e antecedência por chaves distintas. Em cada rodada, a programação compara os horários atuais aos snapshots, cancela pendências antigas e gera novas ocorrências sem duplicar. O clique antigo é invalidado pela conferência dos snapshots. A programação usa `America/Sao_Paulo` e se encerra para atendimento cancelado ou já confirmado. As variantes reutilizam o template de confirmação e seus botões.

## Arquivos

- Migrations novas: `20261128122840_cobrancas_whatsapp_producao.sql` e `20261128123200_lembretes_multiplos_whatsapp_producao.sql`. Aplicar em ordem, após as três migrations da v2 e após ensaio de restauração.
- `supabase/functions/enviar-whatsapp-producao/handler.ts`: fluxo de reserva existente, programação de lembretes, nova flag independente de cobrança piloto e revalidação final.
- `supabase/functions/_shared/whatsapp-producao/cobranca.ts`: validação estrita e montagem dos parâmetros aprovados.
- `frontend/src/mensageria/MensageriaProducao.tsx`: administração e histórico por unidade.
- `scripts/testar-ciclo-whatsapp-producao.mjs`: integração sintética e modo opcional de duas sessões nativas. `testesCobranca.ts`: envio simulado, template pendente e quitação após reserva.

## Validação

O ensaio isolado executa a rotina de status 032 extraída do repositório e o wrapper financeiro 056. A origem da função 045 pode ser apontada por `KAZA_TEST_FINANCEIRO_045_SQL`. Sem essa variável, a fixture fornece um substituto explícito para essa leitura. A estrutura sintética não instala o conjunto integral de gatilhos da Agenda, renovação comercial ou pagamentos, nem comprova múltiplas sessões.

Para o modo nativo, iniciar um cluster local descartável e vazio com banco `kaza_whatsapp_fixture_*`. Instalar o cliente Node `pg` em pasta de testes e executar `node scripts/testar-ciclo-whatsapp-producao.mjs <URL-file-do-módulo-pg> --postgres` com `KAZA_TEST_DATABASE_URL` apontando para loopback. O teste verifica a identidade do banco, mantém a primeira transação aberta para concorrência de reserva e cliques e sincroniza a quitação concorrente com observação de `pg_blocking_pids`. A versão nativa ainda não rodou.

A tentativa de iniciar o PostgreSQL 17 em loopback na porta 55491 falhou ao abrir o socket com `Permission denied`. A 5432 e a 55432 não responderam. O diretório de restauração de setembro tem PID antigo sem processo vivo e não foi reiniciado. Docker Desktop segue sem daemon nos contextos consultados. A validação de imagem, início, assets, fallback SPA e healthcheck fica para runner autorizado. O `Dockerfile.production` foi preservado.

## Backup privado

No painel: **projeto de produção → Database → Settings → SSL Configuration → Download Certificate**. Em **Connect**, copiar host e usuário da conexão direta ou do Session Pooler 5432. Não escrever a senha em linha de comando, variável persistente ou chat.

```powershell
.\scripts\backup-producao-privado.ps1 -Servidor '<host exato do Connect>' -CertificadoRaiz '<caminho da CA oficial>' -SomenteVerificar
```

Depois da verificação de identidade, repetir sem `-SomenteVerificar` e validar a restauração isolada. Referência oficial: https://supabase.com/docs/guides/database/connecting-to-postgres

## Implantação e rollback

Manter todas as flags de worker, envio piloto e cobrança piloto ausentes ou falsas. Homologar a estrutura e o RPC de status com gatilhos comerciais reais. Verificar aprovação de template de cobrança na WABA, destinatário piloto e prazo. Nenhuma publicação fica autorizada por este documento.

No Coolify, preparar recurso comercial independente com Dockerfile de produção, contexto raiz, porta 80 e `/healthz`, mantendo Vercel, páginas legais e homologação em execução. Usar URL de teste sem mudar DNS. Validar autenticação, agenda em cards, rotas profundas e configuração de Supabase antes de solicitar autorização de publicação.

Em regressão, desativar o worker e as flags, suspender o recurso paralelo e preservar as tentativas para reconciliação. Se necessário revogar a execução das novas RPCs. Não reabrir tentativas incertas. Reverter a imagem pelo Coolify e manter o apontamento comercial anterior. Rollback de estrutura depende do backup restaurável e da revisão do impacto sobre dados persistidos.
