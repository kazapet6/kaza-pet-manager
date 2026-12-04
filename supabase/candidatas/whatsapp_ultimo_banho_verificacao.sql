-- Testes de predicado, somente leitura, sem dados de clientes ou envio.
-- Executados em HML em 04/12/2026: 10/10 passaram.
with casos(nome,total,usados,restantes,concluido,consumo_novo,esperado) as (
 values ('semanal_4_de_4',4,4,0,true,true,true),
 ('quinzenal_2_de_2',2,2,0,true,true,true),
 ('semanal_3_de_4',4,3,1,true,true,false),
 ('quinzenal_1_de_2',2,1,1,true,true,false),
 ('cancelamento_sem_creditos',4,3,0,true,true,false),
 ('saldo_reaproveitavel',4,3,1,true,true,false),
 ('atendimento_nao_concluido',4,4,0,false,true,false),
 ('evento_repetido',4,4,0,true,false,false),
 ('saldo_vazio',0,0,0,true,true,false),
 ('saldo_nulo',4,4,null::int,true,true,false)
)
select nome, esperado,
 coalesce(total>0 and usados is not distinct from total and restantes is not distinct from 0
 and concluido and consumo_novo,false) obtido,
 esperado is not distinct from coalesce(total>0 and usados is not distinct from total
 and restantes is not distinct from 0 and concluido and consumo_novo,false) passou
from casos;
-- Proposta de modelo UTILITY (não submetida nem aprovada):
-- Olá, {{NOME_TUTOR}}! 💚
-- O último banho do pacote de {{NOME_PET}} foi concluído.
-- 📋 Pacote: {{NOME_PACOTE}}
-- Banhos utilizados: {{BANHOS_UTILIZADOS}} de {{TOTAL_BANHOS_PACOTE}}.
-- Agradecemos pela confiança!
-- Evitar prometer renovação, pagamento ou próxima data: eventos independentes.
-- PENDÊNCIAS: HML não tem as tabelas de regras/outbox nem as RPCs de produção.
-- Sincronizar dependências sem clientes reais; testar trigger, duplicidade por ciclo,
-- estorno entre captura/autorização, escopo, consentimento, modelo aprovado e WAMID.
-- Validar as allowlists da interface e da Edge Function antes da liberação.
-- Nenhuma alteração aplicada em produção.
