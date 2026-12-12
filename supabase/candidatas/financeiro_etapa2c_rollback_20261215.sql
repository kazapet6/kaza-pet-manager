-- ROLLBACK da Etapa 2c (só HML). Desfaz o suporte a botões no editor. Recusa se alguma regra de cobrança já foi ativada.
set local lock_timeout = '2s';
do $r$
begin
  if exists (select 1 from mensageria_interna.whatsapp_regras_evento where evento_codigo like 'COBRANCA\_%' and lote_ativo_desde is not null) then
    raise exception 'ROLLBACK RECUSADO: ha regra de cobranca ativa; desligue antes';
  end if;
  drop function if exists mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text,text[]);
  create function mensageria_interna.whatsapp_ativar_modelo_verificado(p_empresa uuid,p_unidade uuid,p_rascunho uuid,p_evento text,p_meta_id text,p_meta_nome text,p_meta_corpo text)
  returns boolean language plpgsql security definer set search_path='' set lock_timeout='2s' as $f$
  declare instante timestamptz:=clock_timestamp();
  begin
    if not mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa,p_unidade) and not exists(select 1 from mensageria_interna.whatsapp_outbox_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.modo='comercial') then return false;end if;
    if p_evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
      return false;
    end if;
    update mensageria_interna.whatsapp_regras_evento r set
      validada_em=instante,lote_ativo_desde=instante
    where (r.empresa_id,r.unidade_id,r.evento_codigo,r.modelo_rascunho_id)=(p_empresa,p_unidade,p_evento,p_rascunho)
      and r.meta_template_id=p_meta_id and r.meta_nome=p_meta_nome and r.meta_idioma='pt_BR' and r.meta_corpo=p_meta_corpo
      and r.lote_ativo_desde is null and r.janela_inicio<r.janela_fim
      and (p_evento<>'RESUMO_USO_PACOTE' or exists (select 1 from public.servicos s where s.id=r.servico_banho_id and s.ativo));
    return found;
  end;
  $f$;
  revoke all on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role;
  grant execute on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text) to service_role;
  if md5((select prosrc from pg_proc where oid='mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text)'::regprocedure)) <> '4e6f5d0055e879ac72eb12a11a3cc51b' then
    raise exception 'ROLLBACK: funcao restaurada nao confere com o original';
  end if;
end $r$;
-- whatsapp_admin_automacoes: restaurar a partir da versao anterior do repositório (migration original) e depois:
--   alter table mensageria_interna.whatsapp_regras_evento drop constraint whatsapp_regras_evento_meta_botoes_check;
--   alter table mensageria_interna.whatsapp_regras_evento drop column meta_botoes;
--   delete from public.mensageria_variaveis_catalogo where codigo in ('NOME_CLIENTE','VALOR_TOTAL','QTD_PENDENCIAS','DATA_VENCIMENTO_MAIS_ANTIGO','DATA_VENCIMENTO');
