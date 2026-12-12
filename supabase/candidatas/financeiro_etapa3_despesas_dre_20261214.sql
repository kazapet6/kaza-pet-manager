-- CANDIDATA (rascunho): Financeiro, Etapa 3 — despesas e DRE (regime de CAIXA). NÃO aplicar em produção sem o "sim" do dono.
-- Só HML por enquanto. Rollback: financeiro_etapa3_rollback_20261214.sql
-- Regime de caixa: receita pela data efetiva do recebimento; despesa pela data do PAGAMENTO; perda pela data do perdão (fuso São Paulo).
-- Despesa NUNCA é apagada: só anulada (com motivo, quem e quando). Só o servidor acessa (RLS ligada, sem política).
set local lock_timeout = '2s';

create table public.financeiro_categorias_despesa (
  id uuid primary key default gen_random_uuid(),
  nome text not null check (length(btrim(nome)) >= 2),
  ativa boolean not null default true,
  ordem integer not null default 100,
  criado_em timestamptz not null default now()
);
create unique index financeiro_categoria_nome_uq on public.financeiro_categorias_despesa (lower(btrim(nome)));
insert into public.financeiro_categorias_despesa(nome, ordem) values
  ('Aluguel',10),('Energia',20),('Água',30),('Internet',40),('Salários e encargos',50),('Produtos e insumos',60),
  ('Marketing',70),('Impostos',80),('Manutenção e equipamentos',90),('Outros',100);

create table public.financeiro_despesas (
  id uuid primary key default gen_random_uuid(),
  descricao text not null check (length(btrim(descricao)) >= 2),
  categoria_id uuid not null references public.financeiro_categorias_despesa(id),
  valor numeric(12,2) not null check (valor > 0),
  data_vencimento date not null,
  data_pagamento date,
  status text not null default 'pendente' check (status in ('pendente','pago')),
  fornecedor text,
  observacao text,
  recorrencia_mensal boolean not null default false,
  serie_id uuid,
  criado_por uuid not null,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  anulada_em timestamptz,
  anulada_por uuid,
  motivo_anulacao text,
  check ((status = 'pago') = (data_pagamento is not null)),
  check ((anulada_em is null and anulada_por is null and motivo_anulacao is null)
      or (anulada_em is not null and anulada_por is not null and length(btrim(motivo_anulacao)) >= 3))
);
create index financeiro_despesas_pagamento_idx on public.financeiro_despesas (data_pagamento) where status = 'pago' and anulada_em is null;
create index financeiro_despesas_vencimento_idx on public.financeiro_despesas (data_vencimento) where status = 'pendente' and anulada_em is null;

create function public.financeiro_despesas_nao_apagar() returns trigger language plpgsql set search_path to '' as $$
begin raise exception 'Despesa nunca e apagada: use anular.' using errcode = '42501'; end $$;
create trigger financeiro_despesas_sem_delete before delete on public.financeiro_despesas
  for each row execute function public.financeiro_despesas_nao_apagar();

alter table public.financeiro_categorias_despesa enable row level security;
alter table public.financeiro_despesas enable row level security;
revoke all on public.financeiro_categorias_despesa, public.financeiro_despesas from public, anon, authenticated;
grant select, insert, update on public.financeiro_categorias_despesa, public.financeiro_despesas to service_role;

-- ENTRADAS do período (mesma regra da Etapa 1: pacote 1x por ciclo na data efetiva; avulso/adicionais pelos recebimentos)
create or replace function public.financeiro_entradas_periodo(p_inicio date, p_fim date)
 returns table(origem text, valor numeric, dia date)
 language sql stable security definer set search_path to ''
as $$
  with pac as (
    select e.*, row_number() over (partition by e.detalhes->>'cicloId' order by e.ocorrido_em, e.id) rn
    from public.contrato_eventos e where e.tipo = 'pagamento_integral_ciclo'
  ), todas as (
    select 'pacote'::text o, coalesce((e.detalhes->>'valor')::numeric, 0) v,
           coalesce(e.data_efetiva_recebimento, (e.ocorrido_em at time zone 'America/Sao_Paulo')::date) d
    from pac e join public.contratos ct on ct.id = e.contrato_id where e.rn = 1
    union all
    select 'avulso', rc.valor, coalesce(rc.data_efetiva_recebimento, (rc.recebido_em at time zone 'America/Sao_Paulo')::date)
    from public.atendimento_recebimentos rc join public.atendimentos a on a.id = rc.atendimento_id
  )
  select o, v, d from todas where d between p_inicio and p_fim;
$$;

-- Um período do DRE (receita − perdas − despesas pagas = resultado)
create or replace function public.financeiro_dre_periodo(p_inicio date, p_fim date)
 returns jsonb language sql stable security definer set search_path to ''
as $$
  with rec as (select coalesce(sum(valor),0) total, coalesce(sum(valor) filter (where origem='pacote'),0) pacotes,
                      coalesce(sum(valor) filter (where origem='avulso'),0) avulsos from public.financeiro_entradas_periodo(p_inicio, p_fim)),
  per as (select coalesce(sum(valor),0) total from public.financeiro_perdas where dia between p_inicio and p_fim),
  cat as (select c.id, c.nome, sum(d.valor) total from public.financeiro_despesas d join public.financeiro_categorias_despesa c on c.id = d.categoria_id
          where d.status = 'pago' and d.anulada_em is null and d.data_pagamento between p_inicio and p_fim group by c.id, c.nome),
  dsp as (select coalesce(sum(total),0) total from cat)
  select jsonb_build_object('inicio', p_inicio, 'fim', p_fim, 'receita', rec.total, 'pacotes', rec.pacotes, 'avulsos', rec.avulsos,
    'perdas', per.total, 'despesas', dsp.total, 'resultado', rec.total - per.total - dsp.total,
    'porCategoria', coalesce((select jsonb_agg(jsonb_build_object('categoriaId', id, 'nome', nome, 'total', total) order by total desc, nome) from cat), '[]'::jsonb))
  from rec, per, dsp;
$$;

-- DRE completo: período + período anterior (mês cheio → mês anterior cheio; senão, mesma duração logo antes) + despesas a pagar (fora do resultado)
create or replace function public.financeiro_dre(p_inicio date, p_fim date)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare ant_ini date; ant_fim date; hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if p_inicio is null or p_fim is null or p_fim < p_inicio or p_fim - p_inicio > 366 then
    return jsonb_build_object('status','invalido','codigo','PERIODO_INVALIDO','mensagem','Período inválido.');
  end if;
  if extract(day from p_inicio) = 1 and p_fim = (date_trunc('month', p_inicio) + interval '1 month - 1 day')::date then
    ant_ini := (p_inicio - interval '1 month')::date; ant_fim := p_inicio - 1;
  else
    ant_fim := p_inicio - 1; ant_ini := ant_fim - (p_fim - p_inicio);
  end if;
  return jsonb_build_object('status','ok','hoje',hoje,
    'atual', public.financeiro_dre_periodo(p_inicio, p_fim),
    'anterior', public.financeiro_dre_periodo(ant_ini, ant_fim),
    'aPagar', jsonb_build_object(
      'total', (select coalesce(sum(d.valor),0) from public.financeiro_despesas d where d.status='pendente' and d.anulada_em is null),
      'vencidas', (select coalesce(sum(d.valor),0) from public.financeiro_despesas d where d.status='pendente' and d.anulada_em is null and d.data_vencimento < hoje),
      'itens', coalesce((select jsonb_agg(to_jsonb(x) order by x.data_vencimento, x.id) from (
          select d.id, d.descricao, c.nome categoria, d.valor, d.data_vencimento, d.fornecedor, (d.data_vencimento < hoje) vencida
          from public.financeiro_despesas d join public.financeiro_categorias_despesa c on c.id = d.categoria_id
          where d.status='pendente' and d.anulada_em is null order by d.data_vencimento, d.id limit 200) x), '[]'::jsonb)));
end $$;

-- Lista de despesas (filtro por período, categoria e situação). O período vale pela data de pagamento (pagas) ou de vencimento (pendentes).
create or replace function public.financeiro_despesas_listar(p_inicio date, p_fim date, p_categoria uuid default null, p_status text default null, p_incluir_anuladas boolean default false)
 returns jsonb language sql stable security definer set search_path to ''
as $$
  select jsonb_build_object('status','ok',
    'categorias', coalesce((select jsonb_agg(to_jsonb(c) order by c.ordem, c.nome) from (select id, nome, ativa, ordem from public.financeiro_categorias_despesa) c), '[]'::jsonb),
    'despesas', coalesce((select jsonb_agg(to_jsonb(x) order by x.data_ref desc, x.id) from (
      select d.id, d.descricao, d.categoria_id, c.nome categoria, d.valor, d.data_vencimento, d.data_pagamento, d.status, d.fornecedor, d.observacao,
             d.recorrencia_mensal, d.serie_id, d.anulada_em, d.motivo_anulacao, coalesce(d.data_pagamento, d.data_vencimento) data_ref
      from public.financeiro_despesas d join public.financeiro_categorias_despesa c on c.id = d.categoria_id
      where coalesce(d.data_pagamento, d.data_vencimento) between p_inicio and p_fim
        and (p_categoria is null or d.categoria_id = p_categoria)
        and (p_status is null or d.status = p_status)
        and (p_incluir_anuladas or d.anulada_em is null)
      order by coalesce(d.data_pagamento, d.data_vencimento) desc, d.id limit 500) x), '[]'::jsonb));
$$;

-- Lançar despesa (com recorrência mensal opcional: cria N lançamentos pendentes, um por mês)
create or replace function public.financeiro_despesa_lancar(p_usuario uuid, p_dados jsonb)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); v_valor numeric; v_venc date; v_pago date; v_cat uuid; v_n int; v_serie uuid; v_ids uuid[] := '{}'; v_id uuid; k int;
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  begin
    v_valor := round((d->>'valor')::numeric, 2); v_venc := (d->>'dataVencimento')::date; v_cat := (d->>'categoriaId')::uuid;
    v_pago := nullif(d->>'dataPagamento','')::date; v_n := coalesce(nullif(d->>'recorrenciaMeses','')::int, 1);
  exception when others then return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Dados inválidos.');
  end;
  if p_usuario is null or v_valor is null or v_valor <= 0 or v_venc is null or length(btrim(coalesce(d->>'descricao',''))) < 2 then
    return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Confira descrição, valor e vencimento.'); end if;
  if v_n < 1 or v_n > 24 then return jsonb_build_object('status','invalido','codigo','RECORRENCIA_INVALIDA','mensagem','Recorrência de 1 a 24 meses.'); end if;
  if not exists (select 1 from public.financeiro_categorias_despesa c where c.id = v_cat and c.ativa) then
    return jsonb_build_object('status','invalido','codigo','CATEGORIA_INVALIDA','mensagem','Categoria inexistente ou desativada.'); end if;
  if v_pago is not null and v_pago > hoje then return jsonb_build_object('status','invalido','codigo','DATA_PAGAMENTO_FUTURA','mensagem','A data de pagamento não pode ser futura.'); end if;
  if v_pago is not null and v_n > 1 then return jsonb_build_object('status','invalido','codigo','PAGAMENTO_COM_RECORRENCIA','mensagem','Lance a recorrência como pendente e marque cada mês como pago.'); end if;
  v_serie := case when v_n > 1 then gen_random_uuid() end;
  for k in 0 .. v_n - 1 loop
    insert into public.financeiro_despesas(descricao, categoria_id, valor, data_vencimento, data_pagamento, status, fornecedor, observacao, recorrencia_mensal, serie_id, criado_por)
    values (btrim(d->>'descricao'), v_cat, v_valor, (v_venc + make_interval(months => k))::date, v_pago, case when v_pago is null then 'pendente' else 'pago' end,
            nullif(btrim(d->>'fornecedor'),''), nullif(btrim(d->>'observacao'),''), v_n > 1, v_serie, p_usuario) returning id into v_id;
    v_ids := v_ids || v_id;
  end loop;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('despesa_lancar', p_usuario, jsonb_build_object('ids', v_ids, 'valor', v_valor, 'meses', v_n));
  return jsonb_build_object('status','ok','ids',to_jsonb(v_ids));
end $$;

create or replace function public.financeiro_despesa_editar(p_usuario uuid, p_id uuid, p_dados jsonb)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); x public.financeiro_despesas; v_valor numeric; v_venc date; v_cat uuid;
begin
  select * into x from public.financeiro_despesas where id = p_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','DESPESA_NAO_ENCONTRADA','mensagem','Despesa não encontrada.'); end if;
  if x.anulada_em is not null then return jsonb_build_object('status','invalido','codigo','DESPESA_ANULADA','mensagem','Despesa anulada não pode ser editada.'); end if;
  begin
    v_valor := coalesce(round(nullif(d->>'valor','')::numeric, 2), x.valor); v_venc := coalesce(nullif(d->>'dataVencimento','')::date, x.data_vencimento);
    v_cat := coalesce(nullif(d->>'categoriaId','')::uuid, x.categoria_id);
  exception when others then return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Dados inválidos.');
  end;
  if v_valor <= 0 or not exists (select 1 from public.financeiro_categorias_despesa c where c.id = v_cat and (c.ativa or c.id = x.categoria_id)) then
    return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','Confira valor e categoria.'); end if;
  update public.financeiro_despesas set descricao = coalesce(nullif(btrim(d->>'descricao'),''), descricao), categoria_id = v_cat, valor = v_valor, data_vencimento = v_venc,
    fornecedor = case when d ? 'fornecedor' then nullif(btrim(d->>'fornecedor'),'') else fornecedor end,
    observacao = case when d ? 'observacao' then nullif(btrim(d->>'observacao'),'') else observacao end, atualizado_em = now() where id = p_id;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('despesa_editar', p_usuario, jsonb_build_object('id', p_id, 'antes', to_jsonb(x), 'dados', d));
  return jsonb_build_object('status','ok');
end $$;

create or replace function public.financeiro_despesa_pagar(p_usuario uuid, p_id uuid, p_data date)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare x public.financeiro_despesas; hoje date := (now() at time zone 'America/Sao_Paulo')::date; dia date := coalesce(p_data, (now() at time zone 'America/Sao_Paulo')::date);
begin
  select * into x from public.financeiro_despesas where id = p_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','DESPESA_NAO_ENCONTRADA','mensagem','Despesa não encontrada.'); end if;
  if x.anulada_em is not null then return jsonb_build_object('status','invalido','codigo','DESPESA_ANULADA','mensagem','Despesa anulada.'); end if;
  if x.status = 'pago' then return jsonb_build_object('status','invalido','codigo','JA_PAGA','mensagem','Esta despesa já está paga.'); end if;
  if dia > hoje then return jsonb_build_object('status','invalido','codigo','DATA_PAGAMENTO_FUTURA','mensagem','A data de pagamento não pode ser futura.'); end if;
  update public.financeiro_despesas set status = 'pago', data_pagamento = dia, atualizado_em = now() where id = p_id;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('despesa_pagar', p_usuario, jsonb_build_object('id', p_id, 'dataPagamento', dia, 'valor', x.valor));
  return jsonb_build_object('status','ok');
end $$;

create or replace function public.financeiro_despesa_anular(p_usuario uuid, p_id uuid, p_motivo text)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare x public.financeiro_despesas; m text := btrim(coalesce(p_motivo,''));
begin
  if length(m) < 3 then return jsonb_build_object('status','invalido','codigo','MOTIVO_OBRIGATORIO','mensagem','Informe o motivo da anulação.'); end if;
  select * into x from public.financeiro_despesas where id = p_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','DESPESA_NAO_ENCONTRADA','mensagem','Despesa não encontrada.'); end if;
  if x.anulada_em is not null then return jsonb_build_object('status','invalido','codigo','JA_ANULADA','mensagem','Despesa já anulada.'); end if;
  update public.financeiro_despesas set anulada_em = now(), anulada_por = p_usuario, motivo_anulacao = m, atualizado_em = now() where id = p_id;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('despesa_anular', p_usuario, jsonb_build_object('id', p_id, 'motivo', m, 'valor', x.valor));
  return jsonb_build_object('status','ok');
end $$;

create or replace function public.financeiro_categoria_salvar(p_usuario uuid, p_id uuid, p_nome text, p_ativa boolean)
 returns jsonb language plpgsql security definer set search_path to ''
as $$
declare n text := btrim(coalesce(p_nome,'')); v_id uuid;
begin
  if length(n) < 2 or length(n) > 60 then return jsonb_build_object('status','invalido','codigo','NOME_INVALIDO','mensagem','Nome da categoria inválido.'); end if;
  begin
    if p_id is null then
      insert into public.financeiro_categorias_despesa(nome, ativa, ordem) values (n, coalesce(p_ativa, true), 200) returning id into v_id;
    else
      update public.financeiro_categorias_despesa set nome = n, ativa = coalesce(p_ativa, ativa) where id = p_id returning id into v_id;
      if v_id is null then return jsonb_build_object('status','invalido','codigo','CATEGORIA_NAO_ENCONTRADA','mensagem','Categoria não encontrada.'); end if;
    end if;
  exception when unique_violation then return jsonb_build_object('status','invalido','codigo','CATEGORIA_DUPLICADA','mensagem','Já existe uma categoria com esse nome.');
  end;
  insert into public.financeiro_auditoria(acao, usuario_id, detalhes) values ('categoria_salvar', p_usuario, jsonb_build_object('id', v_id, 'nome', n, 'ativa', p_ativa));
  return jsonb_build_object('status','ok','id',v_id);
end $$;

do $$
declare f text;
begin
  foreach f in array array['public.financeiro_entradas_periodo(date,date)','public.financeiro_dre_periodo(date,date)','public.financeiro_dre(date,date)',
    'public.financeiro_despesas_listar(date,date,uuid,text,boolean)','public.financeiro_despesa_lancar(uuid,jsonb)','public.financeiro_despesa_editar(uuid,uuid,jsonb)',
    'public.financeiro_despesa_pagar(uuid,uuid,date)','public.financeiro_despesa_anular(uuid,uuid,text)','public.financeiro_categoria_salvar(uuid,uuid,text,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
