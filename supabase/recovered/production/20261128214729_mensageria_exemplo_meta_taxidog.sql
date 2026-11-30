begin; set local lock_timeout='2s'; CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_modelos_meta_leitura(p_empresa uuid, p_unidade uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '5s'
AS $function$
declare r jsonb;
begin
  if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_acao='modelo' then
    select jsonb_build_object('id',d.id,'evento',d.evento_codigo,'versao',d.versao,'texto',d.texto,
      'exemplos',coalesce((select jsonb_object_agg(v.codigo,case when d.evento_codigo='COMPROVANTE_AGENDAMENTO_TAXIDOG' and v.codigo='HORARIO_AGENDAMENTO' then 'entre 09h e 09h30 (busca)' else v.exemplo end) from public.mensageria_variaveis_catalogo v
        where e.contexto=any(v.contextos) and length(btrim(v.exemplo)) between 1 and 250),'{}'::jsonb))
      into r
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    join public.mensageria_eventos_catalogo e on e.codigo=d.evento_codigo
    where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade)
      and d.evento_codigo=p_dados->>'evento' and d.versao::text=p_dados->>'versao'
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO');
    return r;
  elsif p_acao='historico' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc,x.id),'[]'::jsonb) from (
      select s.id,s.nome,s.meta_id,s.criado_em,d.evento_codigo,d.versao,
        (select coalesce(jsonb_agg(to_jsonb(h) order by h.id desc),'[]'::jsonb) from (
          select a.id,a.estado,a.observado_em from mensageria_interna.whatsapp_modelos_meta_estados a
          where a.submissao_id=s.id order by a.id desc limit 50
        ) h) as estados
      from mensageria_interna.whatsapp_modelos_meta_submissoes s
      join mensageria_interna.whatsapp_editor_rascunhos d on d.id=s.rascunho_id
      where (s.empresa_id,s.unidade_id)=(p_empresa,p_unidade)
      order by s.criado_em desc,s.id limit 50
    ) x);
  end if;
  raise exception using errcode='22023',message='ACAO_INDISPONIVEL';
end;
$function$; commit;
