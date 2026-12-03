DO $ajuste$
DECLARE n integer;
BEGIN
 UPDATE mensageria_interna.whatsapp_regras_evento r
 SET janela_inicio=time '00:00:00', janela_fim=time '24:00:00'
 FROM mensageria_interna.whatsapp_comercial_config c
 WHERE (r.empresa_id,r.unidade_id)=(c.empresa_id,c.unidade_id)
 AND c.ativo
 AND r.evento_codigo IN ('AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO','RESUMO_USO_PACOTE')
 AND r.janela_inicio=time '08:00:00' AND r.janela_fim=time '19:00:00'
 AND r.lote_ativo_desde IS NOT NULL AND r.validada_em IS NOT NULL;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>3 THEN RAISE EXCEPTION 'Esperadas tres regras transacionais; encontradas %',n; END IF;
END $ajuste$;