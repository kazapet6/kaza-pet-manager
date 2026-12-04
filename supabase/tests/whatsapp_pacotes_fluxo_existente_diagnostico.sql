-- Diagnóstico somente leitura do fluxo já existente em produção.
-- Importante: RESUMO_USO_PACOTE usa mensageria_interna.whatsapp_outbox_eventos,
-- NÃO public.mensageria_eventos.
SELECT evento_codigo,lote_ativo_desde,servico_banho_id,
       meta_nome,meta_template_id,validada_em
FROM mensageria_interna.whatsapp_regras_evento
WHERE evento_codigo='RESUMO_USO_PACOTE';

SELECT (e.ocorrido_em AT TIME ZONE 'America/Sao_Paulo')::date AS dia,
       e.tipo,e.estado_novo,count(*) AS quantidade
FROM public.contrato_credito_eventos e
WHERE e.ocorrido_em >= '2026-11-30'::timestamptz
GROUP BY 1,2,3 ORDER BY 1 DESC,2;

SELECT e.evento_codigo,e.estado,e.ocorrido_em,e.tentativas,
       t.estado AS tentativa_estado,t.wamid
FROM mensageria_interna.whatsapp_outbox_eventos e
LEFT JOIN mensageria_interna.whatsapp_outbox_tentativas t
  ON t.evento_id=e.id
WHERE e.evento_codigo='RESUMO_USO_PACOTE'
ORDER BY e.registrado_em DESC;

-- Verificar se o gatilho original continua instalado:
SELECT pg_get_triggerdef(t.oid)
FROM pg_trigger t
WHERE t.tgrelid='public.contrato_credito_eventos'::regclass
  AND t.tgname='whatsapp_captura_credito_consumido';
