-- CANDIDATA (rascunho): Financeiro, Etapa 2 — PARTE 3: perdão, retomada, cliques dos botões, fila de envio e rotinas.
-- NÃO aplicar em produção sem o "sim" do dono. Só HML por enquanto. As regras de envio continuam DESLIGADAS.
set local lock_timeout = '2s';

-- PERDOAR DÍVIDA: tudo na mesma transação (cria a baixa, zera o saldo, invalida a fila, grava auditoria).
-- Quem chama (Edge Function financeiro-acoes) já exigiu creditos_admin + senha digitada de novo.
create or replace function public.financeiro_perdoar(p_usuario uuid, p_tipo text, p_id uuid, p_motivo text, p_chave uuid)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare b public.financeiro_baixas; d record; v_motivo text := btrim(coalesce(p_motivo, '')); v_cli text; v_baixa uuid;
begin
  if p_usuario is null or p_chave is null or p_id is null or p_tipo not in ('pacote','avulso') then
    return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Dados inválidos.');
  end if;
  if length(v_motivo) < 5 then
    return jsonb_build_object('status','invalido','codigo','MOTIVO_OBRIGATORIO','mensagem','Informe o motivo do perdão.');
  end if;
  select * into b from public.financeiro_baixas x where x.chave_idempotencia = p_chave;
  if found then return jsonb_build_object('status','ja_registrado','valor',b.valor,'baixaId',b.id); end if;
  if p_tipo = 'pacote' then
    select ct.cliente_id into v_cli from public.contrato_ciclos c join public.contratos ct on ct.id = c.contrato_id where c.id = p_id for update of c;
  else
    select pt.cliente_id into v_cli from public.atendimentos a join public.pets pt on pt.id = a.pet_id where a.id = p_id for update of a;
  end if;
  if v_cli is null then return jsonb_build_object('status','invalido','codigo','DIVIDA_NAO_ENCONTRADA','mensagem','Dívida não encontrada.'); end if;
  select * into d from public.financeiro_dividas(v_cli, null) x
   where (p_tipo = 'pacote' and x.ciclo_id = p_id) or (p_tipo = 'avulso' and x.atendimento_id = p_id);
  if not found or d.saldo <= 0 then
    return jsonb_build_object('status','invalido','codigo','DIVIDA_NAO_ENCONTRADA','mensagem','Esta dívida já foi paga ou perdoada.');
  end if;
  insert into public.financeiro_baixas(tipo, ciclo_id, atendimento_id, cliente_id, contrato_id, valor, motivo, criado_por, chave_idempotencia)
  values ('perdao', d.ciclo_id, d.atendimento_id, v_cli, d.contrato_id, d.saldo, v_motivo, p_usuario, p_chave) returning id into v_baixa;
  if p_tipo = 'pacote' then
    update public.contrato_ciclos set situacao_financeira = 'perdoado' where id = p_id and situacao_financeira = 'pendente';
    update mensageria_interna.whatsapp_outbox_eventos q set invalidado_em = now()
     where q.evento_codigo like 'COBRANCA\_%' and q.invalidado_em is null and q.estado = 'pendente' and q.snapshot->>'ciclo_id' = p_id::text;
  end if;
  update mensageria_interna.whatsapp_outbox_eventos q set invalidado_em = now()
   where q.evento_codigo = 'COBRANCA_DIVIDA_DIARIA' and q.invalidado_em is null and q.estado = 'pendente' and q.snapshot->>'cliente_id' = v_cli
     and not exists (select 1 from public.financeiro_dividas(v_cli, null) y where y.cobrar_hoje and not y.pausada);
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes)
  values ('perdoar_divida', p_usuario, jsonb_build_object('baixaId', v_baixa, 'tipo', p_tipo, 'id', p_id, 'clienteId', v_cli, 'valor', d.saldo, 'motivo', v_motivo));
  return jsonb_build_object('status','ok','baixaId',v_baixa,'valor',d.saldo);
end $$;

-- RETOMAR COBRANÇA (por aviso ou por dívida) e MARCAR AVISO COMO RESOLVIDO
create or replace function public.financeiro_retomar_cobranca(p_usuario uuid, p_aviso uuid, p_ciclo uuid, p_atendimento uuid)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  update public.financeiro_pausas_cobranca p set retomada_em = now(), retomada_por = p_usuario
   where p.retomada_em is null and ((p_aviso is not null and p.aviso_id = p_aviso)
      or (p_ciclo is not null and p.ciclo_id = p_ciclo) or (p_atendimento is not null and p.atendimento_id = p_atendimento));
  get diagnostics n = row_count;
  if p_aviso is not null then
    update public.financeiro_avisos set resolvido_em = coalesce(resolvido_em, now()), resolvido_por = coalesce(resolvido_por, p_usuario) where id = p_aviso;
  end if;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes)
  values ('retomar_cobranca', p_usuario, jsonb_build_object('avisoId', p_aviso, 'cicloId', p_ciclo, 'atendimentoId', p_atendimento, 'pausasRetomadas', n));
  return jsonb_build_object('status','ok','retomadas',n);
end $$;

create or replace function public.financeiro_aviso_resolver(p_usuario uuid, p_aviso uuid)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare ainda int;
begin
  update public.financeiro_avisos set resolvido_em = coalesce(resolvido_em, now()), resolvido_por = coalesce(resolvido_por, p_usuario) where id = p_aviso;
  if not found then return jsonb_build_object('status','invalido','codigo','AVISO_NAO_ENCONTRADO'); end if;
  select count(*) into ainda from public.financeiro_pausas_cobranca p where p.aviso_id = p_aviso and p.retomada_em is null;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes)
  values ('resolver_aviso', p_usuario, jsonb_build_object('avisoId', p_aviso, 'pausasAindaAtivas', ainda));
  return jsonb_build_object('status','ok','pausasAindaAtivas',ainda);
end $$;

-- CLIQUES dos botões "Desconheço esta cobrança" (_D) e "Falar com a equipe" (_E).
-- Reaproveita o recebimento de webhook existente (só LÊ mensageria_webhook_itens_meta). Confere remetente e a mensagem original.
-- Efeito: pausa a cobrança automática daquelas dívidas + cria aviso na tela. A dívida continua em "Quem está devendo".
create or replace function public.financeiro_processar_cliques(p_limite integer default 20)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare it record; ev mensageria_interna.whatsapp_outbox_eventos; m public.financeiro_cobranca_mensagens;
  v_evento uuid; v_acao text; v_tipo text; v_aviso uuid; v_nome text; v_tel text; dv jsonb; n int := 0; ign int := 0;
begin
  for it in
    select i.id as item_id, mm.mensagem,
           case mm.mensagem->>'type' when 'button' then mm.mensagem->'button'->>'payload'
                                     when 'interactive' then mm.mensagem->'interactive'->'button_reply'->>'id' end as payload
    from public.mensageria_webhook_itens_meta i
    join public.mensageria_webhooks_meta w on w.id = i.webhook_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(w.payload->'entry') = 'array' then w.payload->'entry' else '[]'::jsonb end) e(entrada)
    cross join lateral jsonb_array_elements(case when jsonb_typeof(e.entrada->'changes') = 'array' then e.entrada->'changes' else '[]'::jsonb end) ch(alteracao)
    cross join lateral jsonb_array_elements(case when jsonb_typeof(ch.alteracao->'value'->'messages') = 'array' then ch.alteracao->'value'->'messages' else '[]'::jsonb end) mm(mensagem)
    where i.tipo = 'mensagem_inbound' and i.tipo_mensagem in ('button','interactive') and i.created_at >= now() - interval '7 days'
      and w.assinatura_validada_at is not null and w.classificacao = 'processavel' and w.payload->>'object' = 'whatsapp_business_account'
      and ch.alteracao->>'field' = 'messages' and mm.mensagem->>'id' = i.mensagem_externa_id and mm.mensagem->>'type' = i.tipo_mensagem
      and (case mm.mensagem->>'type' when 'button' then mm.mensagem->'button'->>'payload'
                                     when 'interactive' then mm.mensagem->'interactive'->'button_reply'->>'id' end)
          ~ '^KCOB1_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}_[DE]$'
      and not exists (select 1 from public.financeiro_cliques c where c.item_id = i.id)
    order by i.created_at, i.id limit greatest(1, least(coalesce(p_limite, 20), 50))
  loop
    v_evento := substring(it.payload from 7 for 36)::uuid;
    v_acao := right(it.payload, 1);
    select * into ev from mensageria_interna.whatsapp_outbox_eventos q where q.id = v_evento and q.evento_codigo like 'COBRANCA\_%';
    select * into m from public.financeiro_cobranca_mensagens x where x.evento_id = v_evento;
    v_tel := null;
    if ev.id is not null then
      select d.telefone into v_tel from public.mensageria_destinatarios d
       where d.cliente_id = ev.snapshot->>'cliente_id'
         and (ltrim(d.telefone, '+') = it.mensagem->>'from'
              or (length(ltrim(d.telefone, '+')) = 13 and substring(ltrim(d.telefone, '+') from 5 for 1) = '9'
                  and substring(ltrim(d.telefone, '+') from 1 for 4) || substring(ltrim(d.telefone, '+') from 6) = it.mensagem->>'from'))
       limit 1;
    end if;
    if ev.id is null or m.evento_id is null or v_tel is null
       or (v_acao = 'D' and ev.evento_codigo <> 'COBRANCA_DIVIDA_DIARIA')
       or not exists (select 1 from mensageria_interna.whatsapp_outbox_tentativas t
                       where t.evento_id = ev.id and t.wamid is not null and t.wamid = it.mensagem->'context'->>'id') then
      insert into public.financeiro_cliques(item_id, evento_id, acao) values (it.item_id, ev.id, 'ignorado');
      ign := ign + 1; continue;
    end if;
    v_tipo := case v_acao when 'D' then 'desconhece_cobranca' else 'quer_falar_equipe' end;
    select c.nome into v_nome from public.clientes c where c.id = m.cliente_id;
    insert into public.financeiro_avisos(tipo, cliente_id, cliente_nome, valor_total, dividas, texto, evento_id)
    values (v_tipo, m.cliente_id, v_nome, m.valor_total, m.dividas,
            coalesce(v_nome, 'Cliente') || case v_acao when 'D' then ' desconhece a cobrança' else ' quer falar com a equipe' end, ev.id)
    returning id into v_aviso;
    for dv in select * from jsonb_array_elements(m.dividas) loop
      insert into public.financeiro_pausas_cobranca(aviso_id, cliente_id, ciclo_id, atendimento_id, origem)
      values (v_aviso, m.cliente_id, nullif(dv->>'cicloId', '')::uuid, nullif(dv->>'atendimentoId', '')::uuid, v_tipo)
      on conflict do nothing;
    end loop;
    insert into public.financeiro_cliques(item_id, evento_id, acao) values (it.item_id, ev.id, v_tipo);
    insert into public.financeiro_auditoria(acao, detalhes) values ('clique_cobranca', jsonb_build_object('avisoId', v_aviso, 'tipo', v_tipo, 'clienteId', m.cliente_id));
    n := n + 1;
  end loop;
  return jsonb_build_object('status', 'ok', 'processados', n, 'ignorados', ign);
end $$;

revoke all on function public.financeiro_perdoar(uuid,text,uuid,text,uuid) from public, anon, authenticated;
revoke all on function public.financeiro_retomar_cobranca(uuid,uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function public.financeiro_aviso_resolver(uuid,uuid) from public, anon, authenticated;
revoke all on function public.financeiro_processar_cliques(integer) from public, anon, authenticated;
grant execute on function public.financeiro_perdoar(uuid,text,uuid,text,uuid) to service_role;
grant execute on function public.financeiro_retomar_cobranca(uuid,uuid,uuid,uuid) to service_role;
grant execute on function public.financeiro_aviso_resolver(uuid,uuid) to service_role;
grant execute on function public.financeiro_processar_cliques(integer) to service_role;

-- FILA DE ENVIO: whatsapp_outbox_transicao ganha os 3 eventos de cobrança. Mesma guarda de versão das migrations anteriores:
-- só altera se a função atual for exatamente a esperada (md5 do corpo); cada trecho trocado precisa existir UMA única vez.
-- Os eventos antigos (atendimento) seguem o caminho de antes, sem mudança.
create or replace function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then
    raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 70);
  end if;
  return replace(t, de, para);
end $f$;

do $m$
declare v_oid oid := 'mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'::regprocedure; v_def text;
begin
  if md5((select prosrc from pg_proc where oid = v_oid)) <> '8f93bf05c3d74258951129fd45e49537' then
    raise exception 'whatsapp_outbox_transicao mudou desde a versao homologada; revisar antes de aplicar';
  end if;
  v_def := pg_get_functiondef(v_oid);
  -- 1) reservar: aceita os 3 eventos de cobrança
  v_def := pg_temp.troca_uma_vez(v_def, $a$'AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')$a$,
    $a$'AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO','COBRANCA_PACOTE_LEMBRETE','COBRANCA_PACOTE_VENCIMENTO','COBRANCA_DIVIDA_DIARIA')$a$);
  -- 2) reservar: liberação própria + reconferência (saldo, perdão, pausa, domingo/feriado, janela, ocorrência de hoje) com trava
  v_def := pg_temp.troca_uma_vez(v_def, $a$and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em)$a$,
    $a$and (case when q.evento_codigo like 'COBRANCA\_%' then mensageria_interna.whatsapp_cobranca_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em) and coalesce((public.financeiro_cobranca_avaliar(q.id,agora)->>'ok')::boolean,false) else mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em) end)$a$);
  -- 3) preparar/autorizar: reconfere de novo e monta destino e variáveis
  v_def := pg_temp.troca_uma_vez(v_def, $a$if mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null$a$,
    $a$if e.evento_codigo like 'COBRANCA\_%' then
      if e.invalidado_em is null and mensageria_interna.whatsapp_cobranca_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em)
        and e.ocorrido_em>=r.lote_ativo_desde and r.validada_em<=r.lote_ativo_desde
        and instante_local>=r.janela_inicio and instante_local<r.janela_fim
        and e.registrado_em>=agora-interval '24 hours' and r.meta_template_id is not null and r.modelo_rascunho_id is not null then
        dados:=mensageria_interna.whatsapp_cobranca_preparo(p_empresa,p_unidade,e.id,agora);
        destino:=dados->>'telefone';
        dados:=dados-'telefone';
      end if;
    elsif mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null$a$);
  -- 4) botões de resposta rápida seguem junto do pedido de envio
  v_def := pg_temp.troca_uma_vez(v_def, $a$'snapshot',dados,$a$, $a$'snapshot',dados-'_botoes',$a$);
  v_def := pg_temp.troca_uma_vez(v_def, $a$'tags',r.tags_parametros);$a$,
    $a$'tags',r.tags_parametros)||case when dados ? '_botoes' then jsonb_build_object('botoes',dados->'_botoes') else '{}'::jsonb end;$a$);
  execute v_def;
end $m$;

-- ROTINAS (pg_cron). Só criam/processam; com as regras desligadas nada é enfileirado.
--   09:00 de São Paulo = 12:00 UTC, segunda a sábado (domingo nunca; a função também recusa domingo e feriado).
do $m$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('kazapet-financeiro-cobranca-gerar','kazapet-financeiro-cliques');
    perform cron.schedule('kazapet-financeiro-cobranca-gerar', '0 12 * * 1-6', 'select public.financeiro_cobranca_gerar_eventos()');
    perform cron.schedule('kazapet-financeiro-cliques', '* * * * *', 'select public.financeiro_processar_cliques(20)');
  end if;
end $m$;
