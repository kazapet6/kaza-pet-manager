-- F01: candidata de fundação, NÃO instalar automaticamente.
-- Executar somente em banco isolado; promover para migrations após homologação.
-- Sem dependências das tabelas comerciais e sem alterações no schema public.
create schema financeiro_interno;
revoke all on schema financeiro_interno from public, anon, authenticated, service_role;
alter default privileges in schema financeiro_interno revoke all on tables from public, anon, authenticated, service_role;
alter default privileges in schema financeiro_interno revoke execute on functions from public, anon, authenticated, service_role;

create table financeiro_interno.escopos (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  unidade_id uuid not null,
  nome text not null check (length(btrim(nome)) between 1 and 120),
  criado_em timestamptz not null default clock_timestamp(),
  unique (empresa_id, unidade_id)
);
create table financeiro_interno.permissoes (
  escopo_id uuid not null references financeiro_interno.escopos(id),
  usuario_id uuid not null references auth.users(id),
  codigo text not null check (codigo in (
    'permissoes.gerir','contas.gerir','caixa.transferir','caixa.saldo_inicial',
    'receber.registrar','receber.consultar','pagar.registrar','pagar.consultar',
    'relatorios.consultar','ajustes.solicitar','ajustes.aprovar','auditoria.consultar'
  )),
  concedida_em timestamptz not null default clock_timestamp(),
  concedida_por uuid not null references auth.users(id),
  primary key (escopo_id,usuario_id,codigo)
);
create table financeiro_interno.contas (
  id uuid primary key default gen_random_uuid(),
  escopo_id uuid not null references financeiro_interno.escopos(id),
  codigo text not null check (codigo ~ '^[A-Z0-9_]{1,40}$'),
  nome text not null check (length(btrim(nome)) between 1 and 120),
  natureza text not null check (natureza in ('ativo','passivo','receita','despesa','patrimonio')),
  classificacao text not null check (classificacao in ('disponivel','liquidacao','a_receber','a_pagar','credito_cliente','resultado','patrimonio')),
  criado_por uuid not null references auth.users(id),
  criado_em timestamptz not null default clock_timestamp(),
  unique (escopo_id,id), unique (escopo_id,codigo),
  check (
    (natureza='ativo' and classificacao in ('disponivel','liquidacao','a_receber')) or
    (natureza='passivo' and classificacao in ('a_pagar','credito_cliente')) or
    (natureza in ('receita','despesa') and classificacao='resultado') or
    (natureza='patrimonio' and classificacao='patrimonio')
  )
);
create table financeiro_interno.lancamentos (
  id uuid primary key default gen_random_uuid(),
  escopo_id uuid not null references financeiro_interno.escopos(id),
  chave_idempotencia uuid not null,
  origem_tipo text not null check (origem_tipo in ('saldo_inicial','transferencia')),
  origem_id uuid not null,
  data_efetiva date not null,
  descricao text not null check (length(btrim(descricao)) between 1 and 250),
  intencao jsonb not null check (jsonb_typeof(intencao)='object'),
  quantidade_partidas smallint not null check (quantidade_partidas between 2 and 100),
  registrado_por uuid not null references auth.users(id),
  registrado_em timestamptz not null default clock_timestamp(),
  unique (escopo_id,id),
  unique (escopo_id,chave_idempotencia),
  unique (escopo_id,origem_tipo,origem_id)
);
create table financeiro_interno.partidas (
  escopo_id uuid not null,
  lancamento_id uuid not null,
  ordem smallint not null check (ordem between 1 and 100),
  conta_id uuid not null,
  lado text not null check (lado in ('D','C')),
  centavos bigint not null check (centavos between 1 and 1000000000000),
  primary key (lancamento_id,ordem),
  foreign key (escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id),
  foreign key (escopo_id,conta_id) references financeiro_interno.contas(escopo_id,id)
);
create index financeiro_partidas_conta_idx on financeiro_interno.partidas (escopo_id,conta_id,lancamento_id);
create index financeiro_lancamentos_data_idx on financeiro_interno.lancamentos (escopo_id,data_efetiva,id);
create table financeiro_interno.auditoria (
  id uuid primary key default gen_random_uuid(),
  escopo_id uuid not null references financeiro_interno.escopos(id),
  ator_id uuid not null references auth.users(id),
  acao text not null check (acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado')),
  alvo_id uuid not null,
  detalhes jsonb not null check (jsonb_typeof(detalhes)='object'),
  registrado_em timestamptz not null default clock_timestamp()
);
create index financeiro_auditoria_escopo_idx on financeiro_interno.auditoria(escopo_id,registrado_em,id);

-- Sem políticas permissivas: acesso direto proibido inclusive para authenticated.
alter table financeiro_interno.escopos enable row level security;
alter table financeiro_interno.permissoes enable row level security;
alter table financeiro_interno.contas enable row level security;
alter table financeiro_interno.lancamentos enable row level security;
alter table financeiro_interno.partidas enable row level security;
alter table financeiro_interno.auditoria enable row level security;

create function financeiro_interno.negar_mutacao()
returns trigger language plpgsql set search_path='' as $$
begin
  raise exception using errcode='55000',message='FINANCEIRO_REGISTRO_IMUTAVEL';
end
$$;
create trigger lancamentos_imutaveis before update or delete on financeiro_interno.lancamentos
  for each row execute function financeiro_interno.negar_mutacao();
create trigger partidas_imutaveis before update or delete on financeiro_interno.partidas
  for each row execute function financeiro_interno.negar_mutacao();
create trigger auditoria_imutavel before update or delete on financeiro_interno.auditoria
  for each row execute function financeiro_interno.negar_mutacao();

-- Defesa estrutural além da RPC: lote incompleto ou desbalanceado não pode confirmar.
create function financeiro_interno.conferir_partidas()
returns trigger language plpgsql set search_path='' as $$
declare
  v_id uuid;
  v_esperadas integer;
  v_total integer;
  v_d numeric;
  v_c numeric;
begin
  if tg_table_name='lancamentos' then v_id:=new.id;
  else v_id:=new.lancamento_id; end if;
  select quantidade_partidas into strict v_esperadas from financeiro_interno.lancamentos where id=v_id;
  select count(*),coalesce(sum(centavos) filter(where lado='D'),0),coalesce(sum(centavos) filter(where lado='C'),0)
    into v_total,v_d,v_c from financeiro_interno.partidas where lancamento_id=v_id;
  if v_total<>v_esperadas or v_d<=0 or v_d<>v_c then
    raise exception using errcode='23514',message='FINANCEIRO_PARTIDAS_DESBALANCEADAS';
  end if;
  return null;
end
$$;
create constraint trigger conferir_lancamento after insert on financeiro_interno.lancamentos
  deferrable initially deferred for each row execute function financeiro_interno.conferir_partidas();
create constraint trigger conferir_partida after insert on financeiro_interno.partidas
  deferrable initially deferred for each row execute function financeiro_interno.conferir_partidas();

-- Verificação a cada operação, sem confiar em papel escolhido no frontend.
-- Auth uid precisa corresponder a um usuário interno vigente no Auth e a uma permissão no escopo.
create function financeiro_interno.exigir_permissao(p_escopo uuid,p_codigo text)
returns uuid language plpgsql stable security definer set search_path='' as $$
declare v_usuario uuid:=auth.uid();
begin
  if v_usuario is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'internal'
    or not exists(select 1 from auth.users u where u.id=v_usuario and u.raw_app_meta_data->>'role'='internal'
      and (u.banned_until is null or u.banned_until<=clock_timestamp()) and u.deleted_at is null)
    or not exists(select 1 from financeiro_interno.permissoes p where p.escopo_id=p_escopo and p.usuario_id=v_usuario and p.codigo=p_codigo)
  then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
  return v_usuario;
end
$$;

-- Administração de permissões: serializada com todas as demais operações do escopo.
-- O bootstrap inicial (fora da F01) será explícito, revisado e não utiliza credencial automática.
create function financeiro_interno.definir_permissao(p_escopo uuid,p_usuario uuid,p_codigo text,p_conceder boolean)
returns boolean language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare v_ator uuid; v_mudou integer;
begin
  perform financeiro_interno.exigir_permissao(p_escopo,'permissoes.gerir');
  perform id from financeiro_interno.escopos where id=p_escopo for update;
  v_ator:=financeiro_interno.exigir_permissao(p_escopo,'permissoes.gerir');
  if p_usuario is null or p_codigo is null or p_conceder is null then
    raise exception using errcode='22023',message='FINANCEIRO_PERMISSAO_INVALIDA';
  end if;
  if p_conceder then
    if not exists(select 1 from auth.users u where u.id=p_usuario and u.raw_app_meta_data->>'role'='internal' and u.deleted_at is null
      and (u.banned_until is null or u.banned_until<=clock_timestamp())) then
      raise exception using errcode='42501',message='FINANCEIRO_USUARIO_NAO_INTERNO';
    end if;
    insert into financeiro_interno.permissoes(escopo_id,usuario_id,codigo,concedida_por)
      values(p_escopo,p_usuario,p_codigo,v_ator) on conflict do nothing;
  else
    if p_codigo='permissoes.gerir' and exists(select 1 from financeiro_interno.permissoes where escopo_id=p_escopo and usuario_id=p_usuario and codigo=p_codigo)
      and not exists(select 1 from financeiro_interno.permissoes p join auth.users u on u.id=p.usuario_id
        where p.escopo_id=p_escopo and p.codigo=p_codigo and p.usuario_id<>p_usuario and u.raw_app_meta_data->>'role'='internal'
        and u.deleted_at is null and (u.banned_until is null or u.banned_until<=clock_timestamp()))
    then raise exception using errcode='55000',message='FINANCEIRO_ULTIMO_ADMIN'; end if;
    delete from financeiro_interno.permissoes where escopo_id=p_escopo and usuario_id=p_usuario and codigo=p_codigo;
  end if;
  get diagnostics v_mudou=row_count;
  if v_mudou=1 then
    insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
      values(p_escopo,v_ator,case when p_conceder then 'permissao.concedida' else 'permissao.revogada' end,p_usuario,jsonb_build_object('codigo',p_codigo));
  end if;
  return v_mudou=1;
end
$$;

create function financeiro_interno.criar_conta(p_escopo uuid,p_codigo text,p_nome text,p_natureza text,p_classificacao text)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare v_ator uuid; v_conta financeiro_interno.contas%rowtype;
begin
  perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
  perform id from financeiro_interno.escopos where id=p_escopo for update;
  v_ator:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
  select * into v_conta from financeiro_interno.contas where escopo_id=p_escopo and codigo=p_codigo;
  if found then
    if (v_conta.nome,v_conta.natureza,v_conta.classificacao) is distinct from (btrim(p_nome),p_natureza,p_classificacao) then
      raise exception using errcode='23505',message='FINANCEIRO_CONTA_CONFLITANTE';
    end if;
    return v_conta.id;
  end if;
  insert into financeiro_interno.contas(escopo_id,codigo,nome,natureza,classificacao,criado_por)
    values(p_escopo,p_codigo,btrim(p_nome),p_natureza,p_classificacao,v_ator) returning * into v_conta;
  insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
    values(p_escopo,v_ator,'conta.criada',v_conta.id,jsonb_build_object('codigo',p_codigo,'natureza',p_natureza,'classificacao',p_classificacao));
  return v_conta.id;
end
$$;

-- F01 permite apenas saldo inicial e transferência. Outros lançamentos exigirão
-- RPCs específicas, validações comerciais e permissões próprias em F02-F07.
create function financeiro_interno.registrar_lancamento(
  p_escopo uuid,p_chave uuid,p_tipo text,p_origem uuid,p_data date,p_descricao text,
  p_conta_debito uuid,p_conta_credito uuid,p_centavos bigint
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare
  v_ator uuid;
  v_perm text;
  v_intencao jsonb;
  v_reg financeiro_interno.lancamentos%rowtype;
  v_d financeiro_interno.contas%rowtype;
  v_c financeiro_interno.contas%rowtype;
begin
  v_perm:=case p_tipo when 'saldo_inicial' then 'caixa.saldo_inicial' when 'transferencia' then 'caixa.transferir' end;
  if v_perm is null then raise exception using errcode='22023',message='FINANCEIRO_ORIGEM_NAO_SUPORTADA'; end if;
  perform financeiro_interno.exigir_permissao(p_escopo,v_perm);
  if p_chave is null or p_origem is null or p_data is null or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
    or p_descricao is null or length(btrim(p_descricao)) not between 1 and 250 or p_centavos is null or p_centavos not between 1 and 1000000000000
    or p_conta_debito is null or p_conta_credito is null or p_conta_debito=p_conta_credito then
    raise exception using errcode='22023',message='FINANCEIRO_LANCAMENTO_INVALIDO';
  end if;
  -- Lock por escopo: serializa pagamentos/ajustes futuros e alterações de permissões.
  -- Escopo da KAZA PET é pequeno; evita ordem de locks conflitante na fundação.
  perform id from financeiro_interno.escopos where id=p_escopo for update;
  v_ator:=financeiro_interno.exigir_permissao(p_escopo,v_perm);
  v_intencao:=jsonb_build_object('tipo',p_tipo,'origem',p_origem,'data',p_data,'descricao',btrim(p_descricao),
    'debito',p_conta_debito,'credito',p_conta_credito,'centavos',p_centavos);
  select * into v_reg from financeiro_interno.lancamentos where escopo_id=p_escopo and chave_idempotencia=p_chave;
  if found then
    if v_reg.intencao<>v_intencao then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
    return jsonb_build_object('id',v_reg.id,'reutilizado',true);
  end if;
  select * into v_d from financeiro_interno.contas where escopo_id=p_escopo and id=p_conta_debito;
  select * into v_c from financeiro_interno.contas where escopo_id=p_escopo and id=p_conta_credito;
  if v_d.id is null or v_c.id is null then raise exception using errcode='22023',message='FINANCEIRO_CONTA_FORA_ESCOPO'; end if;
  if p_tipo='transferencia' then
    if v_d.classificacao<>'disponivel' or v_c.classificacao<>'disponivel' or p_origem<>p_chave then
      raise exception using errcode='22023',message='FINANCEIRO_TRANSFERENCIA_INVALIDA';
    end if;
  else
    -- Saldo inicial positivo: ativo D / patrimônio C. Negativo: patrimônio D / ativo C.
    if not ((v_d.classificacao='disponivel' and v_c.natureza='patrimonio' and p_origem=v_d.id)
         or (v_c.classificacao='disponivel' and v_d.natureza='patrimonio' and p_origem=v_c.id)) then
      raise exception using errcode='22023',message='FINANCEIRO_SALDO_INICIAL_INVALIDO';
    end if;
    if exists(select 1 from financeiro_interno.partidas where escopo_id=p_escopo and conta_id=p_origem) then
      raise exception using errcode='55000',message='FINANCEIRO_CONTA_JA_MOVIMENTADA';
    end if;
  end if;
  insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
    values(p_escopo,p_chave,p_tipo,p_origem,p_data,btrim(p_descricao),v_intencao,2,v_ator) returning * into v_reg;
  insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
    values(p_escopo,v_reg.id,1,p_conta_debito,'D',p_centavos),
          (p_escopo,v_reg.id,2,p_conta_credito,'C',p_centavos);
  insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
    values(p_escopo,v_ator,'lancamento.registrado',v_reg.id,jsonb_build_object('tipo',p_tipo,'origem',p_origem,'centavos',p_centavos));
  return jsonb_build_object('id',v_reg.id,'reutilizado',false);
end
$$;

-- Visão privada; saldo normal da natureza contábil, agregado com numeric para evitar overflow.
create view financeiro_interno.saldos with (security_invoker=true) as
select c.escopo_id,c.id as conta_id,c.codigo,c.nome,c.natureza,c.classificacao,
  coalesce(sum(case when p.lado=case when c.natureza in ('ativo','despesa') then 'D' else 'C' end then p.centavos else -p.centavos end),0) as saldo_centavos
from financeiro_interno.contas c left join financeiro_interno.partidas p on (p.escopo_id,p.conta_id)=(c.escopo_id,c.id)
group by c.id,c.escopo_id,c.codigo,c.nome,c.natureza,c.classificacao;

-- F01 não concede acesso por Data API nem expõe funções públicas.
revoke all on all tables in schema financeiro_interno from public, anon, authenticated, service_role;
revoke all on all functions in schema financeiro_interno from public, anon, authenticated, service_role;
revoke all on schema financeiro_interno from public, anon, authenticated, service_role;
