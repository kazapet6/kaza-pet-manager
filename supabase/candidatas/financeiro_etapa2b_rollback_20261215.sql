-- ROLLBACK da Etapa 2b (HML): desfaz modo piloto, resposta automática e os 6 feriados extras, voltando ao estado da Etapa 2 (partes 1-3).
-- Segurança: se alguma resposta automática já foi enviada, NÃO desfaz.
set local lock_timeout = '2s';
do $m$ begin
  if exists (select 1 from mensageria_interna.whatsapp_outbox_eventos q where q.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' and q.estado in ('aceita','entregue','lida','despachando','incerta')) then
    raise exception 'Ja existem respostas automaticas enviadas. Nao desfazer sem decisao do dono.';
  end if;
end $m$;
create function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 80); end if;
  return replace(t, de, para);
end $f$;
do $m$
declare v text;
begin
  v := pg_get_functiondef('public.financeiro_cobranca_candidatos(date)'::regprocedure);
  if (length(v) - length(replace(v, ' and public.financeiro_cliente_liberado(d.cliente_id)', ''))) / length(' and public.financeiro_cliente_liberado(d.cliente_id)') <> 3 then raise exception 'filtro do piloto nao encontrado 3 vezes'; end if;
  execute replace(v, ' and public.financeiro_cliente_liberado(d.cliente_id)', '');
end $m$;
do $m$
declare v text;
begin
  v := pg_get_functiondef('public.financeiro_cobranca_previa(date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'janela', '09:00 às 11:00', 'piloto', public.financeiro_piloto_ligado(), 'liberados', (select count(*) from public.financeiro_cobranca_liberados),$a$, $a$'janela', '09:00 às 11:00',$a$);
  execute v;
  v := pg_get_functiondef('public.financeiro_cobranca_avaliar(uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$
  if e.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' then
    select * into r from mensageria_interna.whatsapp_regras_evento x where (x.empresa_id, x.unidade_id, x.evento_codigo) = (e.empresa_id, e.unidade_id, e.evento_codigo);
    if not found or r.lote_ativo_desde is null then return jsonb_build_object('ok', false, 'motivo', 'REGRA_DESLIGADA'); end if;
    return jsonb_build_object('ok', true, 'clienteId', e.snapshot->>'cliente_id');
  end if;$a$, '');
  v := pg_temp.troca_uma_vez(v, $a$
  if not public.financeiro_cliente_liberado(cli) then return jsonb_build_object('ok', false, 'motivo', 'FORA_DO_PILOTO'); end if;$a$, '');
  execute v;
  v := pg_get_functiondef('mensageria_interna.whatsapp_cobranca_preparo(uuid,uuid,uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if e.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' then return jsonb_build_object('NOME_CLIENTE', nome, 'telefone', tel); end if;$a$, '');
  execute v;
  v := pg_get_functiondef('public.financeiro_processar_cliques(integer)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$declare v_r int;
    begin
      insert into mensageria_interna.whatsapp_outbox_eventos(empresa_id, unidade_id, evento_codigo, ocorrencia, ocorrido_em, disponivel_em, snapshot)
      select r.empresa_id, r.unidade_id, 'COBRANCA_RESPOSTA_RECEBIDA', 'cobranca:resposta:' || v_aviso, now(), now(),
             jsonb_build_object('cliente_id', m.cliente_id, 'aviso_id', v_aviso)
        from mensageria_interna.whatsapp_regras_evento r
       where (r.empresa_id, r.unidade_id, r.evento_codigo) = (ev.empresa_id, ev.unidade_id, 'COBRANCA_RESPOSTA_RECEBIDA') and r.lote_ativo_desde is not null
      on conflict do nothing;
      get diagnostics v_r = row_count;
      if v_r = 0 then update public.financeiro_avisos set resposta_estado = 'nao_aplicavel' where id = v_aviso; end if;
    end;
    $a$, '');
  execute v;
  v := pg_get_functiondef('mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'COBRANCA_DIVIDA_DIARIA','COBRANCA_RESPOSTA_RECEBIDA')$a$, $a$'COBRANCA_DIVIDA_DIARIA')$a$);
  execute v;
  if md5((select prosrc from pg_proc where oid = 'mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure)) <> 'e7b94b04bdb86ceb3d77562755538c56' then
    raise exception 'whatsapp_outbox_transicao nao voltou ao estado da parte 3';
  end if;
  v := pg_get_functiondef('public.financeiro_resumo(date,date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$case when exists (select 1 from mensageria_interna.whatsapp_outbox_eventos q where q.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' and q.snapshot->>'aviso_id' = public.financeiro_avisos.id::text and q.estado in ('aceita','entregue','lida')) then 'enviada' else resposta_estado end as resposta_estado$a$, $a$resposta_estado$a$);
  execute v;
end $m$;
delete from mensageria_interna.whatsapp_outbox_eventos where evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA';
delete from mensageria_interna.whatsapp_regras_evento where evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA';
delete from public.mensageria_eventos_catalogo where codigo = 'COBRANCA_RESPOSTA_RECEBIDA';
drop function public.financeiro_piloto_definir(uuid, boolean);
drop function public.financeiro_liberado_remover(uuid, text);
drop function public.financeiro_liberado_adicionar(uuid, text);
drop function public.financeiro_clientes_buscar(text);
drop function public.financeiro_liberados_listar();
drop function public.financeiro_cliente_liberado(text);
drop function public.financeiro_piloto_ligado();
drop table public.financeiro_cobranca_liberados;
delete from public.financeiro_config where chave = 'piloto_somente_liberados';
delete from public.financeiro_feriados where data in ('2026-02-16','2026-02-17','2026-06-04','2027-02-08','2027-02-09','2027-05-27');
