-- CANDIDATA (rascunho): Financeiro, Etapa 2 — PARTE 1: tabelas, configuração, feriados, eventos (DESLIGADOS).
-- NÃO aplicar em produção sem o "sim" do dono. Aplicar primeiro só no HML. Rollback: financeiro_etapa2_rollback_20261213.sql
-- Nada aqui envia mensagem: as 3 regras nascem com lote_ativo_desde nulo (desligadas).
set local lock_timeout = '2s';

-- 1) Estado novo do ciclo: 'perdoado' (quitado sem dinheiro). NÃO reutiliza 'isento'.
alter table public.contrato_ciclos drop constraint contrato_ciclos_situacao_financeira_check;
alter table public.contrato_ciclos add constraint contrato_ciclos_situacao_financeira_check
  check (situacao_financeira = any (array['pendente','parcial','pago','isento','perdoado']));

-- 2) Configuração e feriados
create table public.financeiro_config (
  chave text primary key,
  valor jsonb not null,
  atualizado_em timestamptz not null default now()
);
insert into public.financeiro_config(chave, valor) values
  ('nao_cobrar_feriado_nacional', 'true'::jsonb),   -- LIGADA por decisão do dono
  ('teto_mensagens_dia', 'null'::jsonb);            -- teto existente, porém DESLIGADO (null = sem limite)

create table public.financeiro_feriados (
  data date primary key,
  nome text not null
);
insert into public.financeiro_feriados(data, nome) values
  ('2026-01-01','Confraternização Universal'),('2026-04-03','Sexta-feira Santa'),('2026-04-21','Tiradentes'),
  ('2026-05-01','Dia do Trabalho'),('2026-09-07','Independência'),('2026-10-12','Nossa Senhora Aparecida'),
  ('2026-11-02','Finados'),('2026-11-15','Proclamação da República'),('2026-11-20','Consciência Negra'),
  ('2026-12-25','Natal'),
  ('2027-01-01','Confraternização Universal'),('2027-03-26','Sexta-feira Santa'),('2027-04-21','Tiradentes'),
  ('2027-05-01','Dia do Trabalho'),('2027-09-07','Independência'),('2027-10-12','Nossa Senhora Aparecida'),
  ('2027-11-02','Finados'),('2027-11-15','Proclamação da República'),('2027-11-20','Consciência Negra'),
  ('2027-12-25','Natal');

-- 3) Auditoria simples do Financeiro (perdão, retomada, avisos; Etapa 3 também usa)
create table public.financeiro_auditoria (
  id uuid primary key default gen_random_uuid(),
  acao text not null,
  usuario_id uuid,
  detalhes jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now()
);

-- 4) Perdão de dívida (baixa sem dinheiro). Nunca apaga a dívida: registra a baixa.
create table public.financeiro_baixas (
  id uuid primary key default gen_random_uuid(),
  tipo text not null default 'perdao' check (tipo = 'perdao'),
  ciclo_id uuid references public.contrato_ciclos(id),
  atendimento_id uuid references public.atendimentos(id),
  cliente_id text not null,
  contrato_id uuid,
  valor numeric(12,2) not null check (valor > 0),
  motivo text not null check (length(btrim(motivo)) >= 5),
  criado_por uuid not null,
  criado_em timestamptz not null default now(),
  chave_idempotencia uuid not null unique,
  check ((ciclo_id is null) <> (atendimento_id is null))
);
create unique index financeiro_baixas_ciclo_uq on public.financeiro_baixas(ciclo_id) where ciclo_id is not null;
create unique index financeiro_baixas_atend_uq on public.financeiro_baixas(atendimento_id) where atendimento_id is not null;

-- 5) Avisos ao dono (cliques dos botões) e pausas de cobrança
create table public.financeiro_avisos (
  id uuid primary key default gen_random_uuid(),
  tipo text not null check (tipo in ('desconhece_cobranca','quer_falar_equipe')),
  cliente_id text not null,
  cliente_nome text,
  valor_total numeric(12,2) not null default 0,
  dividas jsonb not null default '[]'::jsonb,
  texto text not null,
  evento_id uuid,
  criado_em timestamptz not null default now(),
  resolvido_em timestamptz,
  resolvido_por uuid,
  resposta_estado text not null default 'pendente' check (resposta_estado in ('pendente','enviada','nao_aplicavel'))
);
create table public.financeiro_pausas_cobranca (
  id uuid primary key default gen_random_uuid(),
  aviso_id uuid references public.financeiro_avisos(id),
  cliente_id text not null,
  ciclo_id uuid references public.contrato_ciclos(id),
  atendimento_id uuid references public.atendimentos(id),
  origem text not null check (origem in ('desconhece_cobranca','quer_falar_equipe')),
  criada_em timestamptz not null default now(),
  retomada_em timestamptz,
  retomada_por uuid,
  check ((ciclo_id is null) <> (atendimento_id is null))
);
create unique index financeiro_pausa_ativa_ciclo_uq on public.financeiro_pausas_cobranca(ciclo_id) where ciclo_id is not null and retomada_em is null;
create unique index financeiro_pausa_ativa_atend_uq on public.financeiro_pausas_cobranca(atendimento_id) where atendimento_id is not null and retomada_em is null;

-- 6) Que dívidas entraram em cada mensagem enviada (para o clique saber o que pausar) e cliques já tratados
create table public.financeiro_cobranca_mensagens (
  evento_id uuid primary key,
  cliente_id text not null,
  dividas jsonb not null,
  valor_total numeric(12,2) not null,
  quantidade integer not null,
  criado_em timestamptz not null default now()
);
create table public.financeiro_cliques (
  item_id uuid primary key,
  evento_id uuid,
  acao text not null,
  processado_em timestamptz not null default now()
);

-- 7) Só o servidor acessa (RLS ligada, sem política, sem acesso de anon/authenticated)
do $$
declare t text;
begin
  foreach t in array array['financeiro_config','financeiro_feriados','financeiro_auditoria','financeiro_baixas',
    'financeiro_avisos','financeiro_pausas_cobranca','financeiro_cobranca_mensagens','financeiro_cliques'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update on public.%I to service_role', t);
  end loop;
end $$;

-- 8) Vista de perdas (insumo do DRE: perda entra no mês do perdão, fuso de São Paulo)
create view public.financeiro_perdas with (security_invoker = true) as
  select b.id, (b.criado_em at time zone 'America/Sao_Paulo')::date as dia, b.valor, b.cliente_id,
         b.ciclo_id, b.atendimento_id, b.motivo
  from public.financeiro_baixas b;
revoke all on public.financeiro_perdas from public, anon, authenticated;
grant select on public.financeiro_perdas to service_role;

-- 9) Eventos no catálogo e regras DESLIGADAS (lote_ativo_desde nulo) com janela 09:00–11:00
insert into public.mensageria_eventos_catalogo(codigo, label, contexto, status, conectavel, descricao) values
  ('COBRANCA_PACOTE_LEMBRETE','Lembrete de pagamento do pacote (2 dias antes)','pacotes','reservado',false,'Aviso 2 dias antes da data do ciclo do pacote.'),
  ('COBRANCA_PACOTE_VENCIMENTO','Pagamento do pacote vence hoje','pacotes','reservado',false,'Aviso no dia da data do ciclo do pacote.'),
  ('COBRANCA_DIVIDA_DIARIA','Cobrança diária de dívida vencida','pacotes','reservado',false,'Uma mensagem por cliente por dia somando as dívidas vencidas.');
insert into mensageria_interna.whatsapp_regras_evento(empresa_id, unidade_id, evento_codigo, janela_inicio, janela_fim, lote_ativo_desde)
  select u.empresa_id, u.unidade_id, c.codigo, '09:00', '11:00', null
  from mensageria_interna.unidades u
  cross join (values ('COBRANCA_PACOTE_LEMBRETE'),('COBRANCA_PACOTE_VENCIMENTO'),('COBRANCA_DIVIDA_DIARIA')) c(codigo)
  on conflict do nothing;
