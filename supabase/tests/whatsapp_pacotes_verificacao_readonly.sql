-- Verificação somente leitura — relatório de consumo de pacote
-- Executar no banco de homologação após instalar a migração.
-- Não usa dados pessoais nem envia mensagens.

-- A) Cada crédito consumido gera exatamente um evento.
WITH origem AS (
 SELECT e.id,e.ciclo_id,e.atendimento_id
 FROM public.contrato_credito_eventos e
 WHERE e.tipo='atendimento_concluido'
   AND e.estado_novo='consumido'
), relacionados AS (
 SELECT o.id,count(m.id) AS quantidade
 FROM origem o LEFT JOIN public.mensageria_eventos m
 ON m.evento_codigo='RESUMO_USO_PACOTE'
 AND m.chave_ocorrencia='credito_consumido:'||o.id::text
 GROUP BY o.id
)
SELECT count(*) FILTER(WHERE quantidade<>1) AS divergencias,
       count(*) AS consumos_auditados FROM relacionados;

-- B) Saldo por item do ciclo: cada crédito consumido conta uma vez,
-- usando o último estado comercial, não somando eventos de histórico.
SELECT cc.id AS ciclo_id,ci.id AS item_id,
 ci.servico_nome_snapshot,
 ci.quantidade_por_ciclo AS contratados,
 count(oi.ocorrencia_id) FILTER(WHERE oi.estado_comercial='consumido') AS consumidos,
 greatest(ci.quantidade_por_ciclo -
   count(oi.ocorrencia_id) FILTER(WHERE oi.estado_comercial='consumido'),0)
   AS restantes
FROM public.contrato_ciclos cc
JOIN public.contrato_itens ci ON ci.contrato_id=cc.contrato_id
LEFT JOIN public.contrato_ciclo_ocorrencia_itens oi
 ON oi.ciclo_id=cc.id AND oi.contrato_item_id=ci.id
GROUP BY cc.id,ci.id,ci.servico_nome_snapshot,ci.quantidade_por_ciclo
ORDER BY cc.id,ci.id;

-- C) Nenhuma duplicidade na outbox.
SELECT evento_codigo,chave_ocorrencia,count(*)
FROM public.mensageria_eventos
WHERE evento_codigo IN ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE')
GROUP BY 1,2 HAVING count(*)>1;
