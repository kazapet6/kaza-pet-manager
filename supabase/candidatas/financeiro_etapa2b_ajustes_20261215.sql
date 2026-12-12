-- CANDIDATA (rascunho): Financeiro, Etapa 2b — ajustes pedidos pelo dono: Carnaval/Corpus Christi, modo piloto (clientes liberados)
-- e resposta automática ao clique (4º modelo, SEM botões). NÃO aplicar em produção sem o "sim" do dono. Só HML. Rollback: financeiro_etapa2b_rollback_20261215.sql
-- Nada aqui liga envio: a regra do 4º modelo nasce DESLIGADA (lote_ativo_desde nulo).
set local lock_timeout = '2s';

-- 1) Dias sem cobrança: Carnaval (segunda e terça) e Corpus Christi, 2026 e 2027
insert into public.financeiro_feriados(data, nome) values
  ('2026-02-16','Carnaval (segunda)'),('2026-02-17','Carnaval (terça)'),('2026-06-04','Corpus Christi'),
  ('2027-02-08','Carnaval (segunda)'),('2027-02-09','Carnaval (terça)'),('2027-05-27','Corpus Christi')
on conflict (data) do nothing;

-- 2) Modo piloto: só clientes da lista recebem cobrança/lembrete (LIGADO por padrão)
insert into public.financeiro_config(chave, valor) values ('piloto_somente_liberados', 'true'::jsonb) on conflict (chave) do nothing;
create table public.financeiro_cobranca_liberados (
  cliente_id text primary key references public.clientes(id),
  criado_em timestamptz not null default now(),
  criado_por uuid
);
alter table public.financeiro_cobranca_liberados enable row level security;
revoke all on public.financeiro_cobranca_liberados from public, anon, authenticated;
grant select, insert, update, delete on public.financeiro_cobranca_liberados to service_role;

create function public.financeiro_piloto_ligado() returns boolean language sql stable security definer set search_path to ''
as $$ select coalesce((select c.valor = 'true'::jsonb from public.financeiro_config c where c.chave = 'piloto_somente_liberados'), true); $$;
create function public.financeiro_cliente_liberado(p_cliente text) returns boolean language sql stable security definer set search_path to ''
as $$ select not public.financeiro_piloto_ligado() or exists (select 1 from public.financeiro_cobranca_liberados l where l.cliente_id = p_cliente); $$;

create function public.financeiro_liberados_listar() returns jsonb language sql stable security definer set search_path to ''
as $$ select jsonb_build_object('status','ok','piloto', public.financeiro_piloto_ligado(),
  'liberados', coalesce((select jsonb_agg(jsonb_build_object('clienteId', l.cliente_id, 'nome', c.nome, 'desde', l.criado_em) order by c.nome, l.cliente_id)
     from public.financeiro_cobranca_liberados l left join public.clientes c on c.id = l.cliente_id), '[]'::jsonb)); $$;
create function public.financeiro_clientes_buscar(p_texto text) returns jsonb language sql stable security definer set search_path to ''
as $$ select jsonb_build_object('status','ok','clientes', coalesce((select jsonb_agg(jsonb_build_object('clienteId', x.id, 'nome', x.nome, 'liberado', public.financeiro_cliente_liberado(x.id) and public.financeiro_piloto_ligado()) order by x.nome)
   from (select c.id, c.nome from public.clientes c where length(btrim(coalesce(p_texto,''))) >= 2 and c.nome ilike '%' || btrim(p_texto) || '%' order by c.nome limit 15) x), '[]'::jsonb)); $$;
create function public.financeiro_liberado_adicionar(p_usuario uuid, p_cliente text) returns jsonb language plpgsql security definer set search_path to ''
as $$ begin
  if p_usuario is null or not exists (select 1 from public.clientes c where c.id = p_cliente) then
    return jsonb_build_object('status','invalido','codigo','CLIENTE_NAO_ENCONTRADO','mensagem','Cliente não encontrado.'); end if;
  insert into public.financeiro_cobranca_liberados(cliente_id, criado_por) values (p_cliente, p_usuario) on conflict do nothing;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('piloto_adicionar', p_usuario, jsonb_build_object('clienteId', p_cliente));
  return jsonb_build_object('status','ok'); end $$;
create function public.financeiro_liberado_remover(p_usuario uuid, p_cliente text) returns jsonb language plpgsql security definer set search_path to ''
as $$ begin
  delete from public.financeiro_cobranca_liberados where cliente_id = p_cliente;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('piloto_remover', p_usuario, jsonb_build_object('clienteId', p_cliente));
  return jsonb_build_object('status','ok'); end $$;
create function public.financeiro_piloto_definir(p_usuario uuid, p_ligado boolean) returns jsonb language plpgsql security definer set search_path to ''
as $$ begin
  if p_ligado is null then return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Dados inválidos.'); end if;
  insert into public.financeiro_config(chave, valor) values ('piloto_somente_liberados', to_jsonb(p_ligado))
    on conflict (chave) do update set valor = excluded.valor, atualizado_em = now();
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('piloto_definir', p_usuario, jsonb_build_object('ligado', p_ligado));
  return jsonb_build_object('status','ok','piloto',p_ligado); end $$;

-- 3) 4º evento: resposta automática ao clique (Utilidade, sem botões). Regra DESLIGADA, janela o dia todo (vale a regra das 24h do clique).
insert into public.mensageria_eventos_catalogo(codigo, label, contexto, status, conectavel, descricao) values
  ('COBRANCA_RESPOSTA_RECEBIDA','Resposta automática ao clique da cobrança','pacotes','reservado',false,'Confirma ao cliente que a resposta foi recebida (enviada em até 24h do clique).');
insert into mensageria_interna.whatsapp_regras_evento(empresa_id, unidade_id, evento_codigo, janela_inicio, janela_fim, lote_ativo_desde)
  select u.empresa_id, u.unidade_id, 'COBRANCA_RESPOSTA_RECEBIDA', '00:00', '23:59:59', null from mensageria_interna.unidades u on conflict do nothing;

-- Ferramenta de troca de texto: cada trecho precisa existir exatamente UMA vez (senão aborta e nada muda).
create function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 80); end if;
  return replace(t, de, para);
end $f$;

do $m$
declare v text;
begin
  -- 3a) candidatos do dia: só clientes liberados (modo piloto) — vale para a geração e para a prévia
  v := pg_get_functiondef('public.financeiro_cobranca_candidatos(date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$where d.cobrar_hoje and not d.pausada and public.financeiro_eh_dia_de_cobranca(p_hoje)$a$,
                                $a$where d.cobrar_hoje and not d.pausada and public.financeiro_eh_dia_de_cobranca(p_hoje) and public.financeiro_cliente_liberado(d.cliente_id)$a$);
  v := pg_temp.troca_uma_vez(v, $a$and public.financeiro_dia_util_anterior(d.data_vencimento - 2) = p_hoje$a$,
                                $a$and public.financeiro_dia_util_anterior(d.data_vencimento - 2) = p_hoje and public.financeiro_cliente_liberado(d.cliente_id)$a$);
  v := pg_temp.troca_uma_vez(v, $a$and public.financeiro_dia_util_anterior(d.data_vencimento) = p_hoje;$a$,
                                $a$and public.financeiro_dia_util_anterior(d.data_vencimento) = p_hoje and public.financeiro_cliente_liberado(d.cliente_id);$a$);
  execute v;
  -- 3b) prévia mostra o modo piloto
  v := pg_get_functiondef('public.financeiro_cobranca_previa(date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'janela', '09:00 às 11:00',$a$, $a$'janela', '09:00 às 11:00', 'piloto', public.financeiro_piloto_ligado(), 'liberados', (select count(*) from public.financeiro_cobranca_liberados),$a$);
  execute v;
  -- 3c) reconferência no envio: resposta automática tem regra própria; cobrança só para liberados
  v := pg_get_functiondef('public.financeiro_cobranca_avaliar(uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if e.invalidado_em is not null then return jsonb_build_object('ok', false, 'motivo', 'INVALIDADO'); end if;$a$,
    $a$if e.invalidado_em is not null then return jsonb_build_object('ok', false, 'motivo', 'INVALIDADO'); end if;
  if e.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' then
    select * into r from mensageria_interna.whatsapp_regras_evento x where (x.empresa_id, x.unidade_id, x.evento_codigo) = (e.empresa_id, e.unidade_id, e.evento_codigo);
    if not found or r.lote_ativo_desde is null then return jsonb_build_object('ok', false, 'motivo', 'REGRA_DESLIGADA'); end if;
    return jsonb_build_object('ok', true, 'clienteId', e.snapshot->>'cliente_id');
  end if;$a$);
  v := pg_temp.troca_uma_vez(v, $a$cli := e.snapshot->>'cliente_id';$a$,
    $a$cli := e.snapshot->>'cliente_id';
  if not public.financeiro_cliente_liberado(cli) then return jsonb_build_object('ok', false, 'motivo', 'FORA_DO_PILOTO'); end if;$a$);
  execute v;
  -- 3d) preparo: a resposta leva só o nome do cliente (sem valores, sem botões)
  v := pg_get_functiondef('mensageria_interna.whatsapp_cobranca_preparo(uuid,uuid,uuid,timestamptz)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$if e.evento_codigo = 'COBRANCA_DIVIDA_DIARIA' then$a$,
    $a$if e.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' then return jsonb_build_object('NOME_CLIENTE', nome, 'telefone', tel); end if;
  if e.evento_codigo = 'COBRANCA_DIVIDA_DIARIA' then$a$);
  execute v;
  -- 3e) clique válido: além do aviso e da pausa, cria o evento da resposta automática (só se a regra estiver ligada)
  v := pg_get_functiondef('public.financeiro_processar_cliques(integer)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$insert into public.financeiro_cliques(item_id, evento_id, acao) values (it.item_id, ev.id, v_tipo);$a$,
    $a$declare v_r int;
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
    insert into public.financeiro_cliques(item_id, evento_id, acao) values (it.item_id, ev.id, v_tipo);$a$);
  execute v;
  -- 3f) fila: aceita o 4º evento (mesma guarda de versão da parte 3)
  if md5((select prosrc from pg_proc where oid = 'mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure)) <> 'e7b94b04bdb86ceb3d77562755538c56' then
    raise exception 'whatsapp_outbox_transicao mudou desde a parte 3; revisar antes de aplicar';
  end if;
  v := pg_get_functiondef('mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$'COBRANCA_DIVIDA_DIARIA')$a$, $a$'COBRANCA_DIVIDA_DIARIA','COBRANCA_RESPOSTA_RECEBIDA')$a$);
  execute v;
  -- 3g) o aviso na tela passa a mostrar "enviada" quando a resposta automática foi aceita pela Meta
  v := pg_get_functiondef('public.financeiro_resumo(date,date)'::regprocedure);
  v := pg_temp.troca_uma_vez(v, $a$texto, criado_em, resposta_estado$a$,
    $a$texto, criado_em, case when exists (select 1 from mensageria_interna.whatsapp_outbox_eventos q where q.evento_codigo = 'COBRANCA_RESPOSTA_RECEBIDA' and q.snapshot->>'aviso_id' = public.financeiro_avisos.id::text and q.estado in ('aceita','entregue','lida')) then 'enviada' else resposta_estado end as resposta_estado$a$);
  execute v;
end $m$;

do $$
declare f text;
begin
  foreach f in array array['public.financeiro_piloto_ligado()','public.financeiro_cliente_liberado(text)','public.financeiro_liberados_listar()','public.financeiro_clientes_buscar(text)',
    'public.financeiro_liberado_adicionar(uuid,text)','public.financeiro_liberado_remover(uuid,text)','public.financeiro_piloto_definir(uuid,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
