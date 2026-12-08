begin;
create schema natal_interna;
revoke all on schema natal_interna from public,anon,authenticated;
grant usage on schema natal_interna to service_role;
create table natal_interna.campanha(
 id boolean primary key default true check(id),
 empresa_id uuid not null, unidade_id uuid not null,
 aberta boolean not null default true,
 encerra_em timestamptz not null default '2027-01-01 00:00:00-03'::timestamptz
);
insert into natal_interna.campanha(empresa_id,unidade_id) select empresa_id,unidade_id from mensageria_interna.whatsapp_outbox_config where modo='comercial';
create table natal_interna.pedidos(
 id uuid primary key default gen_random_uuid(), chave uuid not null unique,
 empresa_id uuid not null, unidade_id uuid not null,
 tutor text not null check(char_length(tutor) between 2 and 100),
 telefone text not null check(telefone ~ '^[+]55[1-9][0-9]{9,10}$'),
 pet text not null check(char_length(pet) between 1 and 80),
 data_preferida date not null check(data_preferida between '2026-12-01' and '2026-12-31'),
 hora_preferida time not null check(hora_preferida between '09:00' and '17:30'),
 servico text not null check(servico in ('banho','banho_tosa','outro','a_definir')),
 transporte text not null check(transporte in ('sim','nao','a_definir')),
 consentimento_contato boolean not null check(consentimento_contato),
 versao_aviso text not null default 'natal-2026-v1',
 estado text not null default 'pendente' check(estado in ('pendente','agendado','arquivado')),
 atendimento_id uuid unique references public.atendimentos(id) on delete restrict,
 criado_em timestamptz not null default clock_timestamp(),
 resolvido_em timestamptz, resolvido_por uuid,
 check((estado='agendado')=(atendimento_id is not null))
);
create index natal_pedidos_criado_idx on natal_interna.pedidos(criado_em);
create index natal_pedidos_telefone_idx on natal_interna.pedidos(telefone,criado_em);
alter table natal_interna.campanha enable row level security;
alter table natal_interna.pedidos enable row level security;
revoke all on all tables in schema natal_interna from public,anon,authenticated;
grant select on natal_interna.campanha to service_role;
grant select,insert,update on natal_interna.pedidos to service_role;

create function public.natal_2026_receber(p_chave uuid,p_tutor text,p_telefone text,p_pet text,p_data date,p_hora time,p_servico text,p_transporte text,p_consentimento boolean)
returns jsonb language plpgsql set search_path='' as $$
declare cfg natal_interna.campanha%rowtype; v_id uuid; v_telefone text; v_agora timestamptz:=clock_timestamp();
begin
 select * into cfg from natal_interna.campanha where id and aberta and encerra_em>v_agora;
 if not found then return jsonb_build_object('codigo','ENCERRADA');end if;
 v_telefone:=mensageria_interna.whatsapp_normalizar_br(p_telefone);
 if p_chave is null or p_tutor is null or char_length(btrim(p_tutor)) not between 2 and 100 or p_pet is null or char_length(btrim(p_pet)) not between 1 and 80
 or v_telefone is null or v_telefone !~ '^[+]55[1-9][0-9]{9,10}$'
 or p_data is null or p_data not between '2026-12-01' and '2026-12-31' or p_data<(v_agora at time zone 'America/Sao_Paulo')::date
 or extract(dow from p_data) not between 2 and 6 or p_hora is null or p_hora not between '09:00' and '17:30'
 or (p_data+p_hora) <= (v_agora at time zone 'America/Sao_Paulo')
 or extract(minute from p_hora)::int%30<>0 or extract(second from p_hora)<>0
 or p_servico is null or p_servico not in ('banho','banho_tosa','outro','a_definir')
 or p_transporte is null or p_transporte not in ('sim','nao','a_definir') or p_consentimento is distinct from true
 then return jsonb_build_object('codigo','DADOS_INVALIDOS'); end if;
 perform pg_advisory_xact_lock(hashtextextended('natal-2026-receber',0));
 if exists(select 1 from natal_interna.pedidos where chave=p_chave or (telefone=v_telefone and lower(pet)=lower(btrim(p_pet)) and data_preferida=p_data and hora_preferida=p_hora and criado_em>v_agora-interval '24 hours' and estado='pendente')) then return jsonb_build_object('codigo','OK');end if;
 if (select count(*) from natal_interna.pedidos where criado_em>v_agora-interval '1 hour')>=120 or (select count(*) from natal_interna.pedidos where telefone=v_telefone and criado_em>v_agora-interval '24 hours')>=6 then return jsonb_build_object('codigo','LIMITE');end if;
 insert into natal_interna.pedidos(chave,empresa_id,unidade_id,tutor,telefone,pet,data_preferida,hora_preferida,servico,transporte,consentimento_contato)
 values(p_chave,cfg.empresa_id,cfg.unidade_id,btrim(p_tutor),v_telefone,btrim(p_pet),p_data,p_hora,p_servico,p_transporte,true) returning id into v_id;
 return jsonb_build_object('codigo','OK');
end $$;
revoke all on function public.natal_2026_receber(uuid,text,text,text,date,time,text,text,boolean) from public,anon,authenticated;
grant execute on function public.natal_2026_receber(uuid,text,text,text,date,time,text,text,boolean) to service_role;

create function public.natal_2026_operador(p_usuario uuid,p_acao text,p_pedido uuid default null,p_atendimento uuid default null,p_pagina integer default 0)
returns jsonb language plpgsql set search_path='' as $$
declare cfg natal_interna.campanha%rowtype; ped natal_interna.pedidos%rowtype; v jsonb;
begin
 select c.* into cfg from natal_interna.campanha c join mensageria_interna.acessos_unidades u on (u.empresa_id,u.unidade_id)=(c.empresa_id,c.unidade_id) where c.id and u.usuario_id=p_usuario;
 if not found then return jsonb_build_object('codigo','SEM_ACESSO');end if;
 if p_acao='listar' then
 select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc,x.id),'[]'::jsonb) into v from (select id,tutor,telefone,pet,data_preferida,hora_preferida,servico,transporte,estado,atendimento_id,criado_em from natal_interna.pedidos where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id) order by criado_em desc,id limit 100 offset greatest(0,least(coalesce(p_pagina,0),1000))*100) x;
 return jsonb_build_object('codigo','OK','pedidos',v,'total',(select count(*) from natal_interna.pedidos where (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id)));end if;
 select * into ped from natal_interna.pedidos where id=p_pedido and (empresa_id,unidade_id)=(cfg.empresa_id,cfg.unidade_id) for update;
 if not found then return jsonb_build_object('codigo','NAO_ENCONTRADO');end if;
 if p_acao='buscar' then
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'tutor',cl.nome,'pet',pt.nome,'data',g.data_operacional,'horario',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI') else to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI') end,'modalidade',g.modalidade,'estado',a.status) order by g.data_operacional,a.inicio_planejado),'[]'::jsonb) into v
 from public.clientes cl join mensageria_interna.clientes_unidades u on u.cliente_id=cl.id join public.pets pt on pt.cliente_id=cl.id join public.atendimentos a on a.pet_id=pt.id join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=cl.id
 where (u.empresa_id,u.unidade_id)=(cfg.empresa_id,cfg.unidade_id) and mensageria_interna.whatsapp_normalizar_br(cl.whatsapp)=ped.telefone and lower(btrim(pt.nome))=lower(ped.pet) and g.data_operacional between '2026-12-01' and '2026-12-31' and a.status not in ('cancelado','faltou') and not exists(select 1 from natal_interna.pedidos q where q.atendimento_id=a.id and q.id<>ped.id);
 return jsonb_build_object('codigo','OK','atendimentos',v);
 elsif p_acao='arquivar' and ped.estado='pendente' then
 update natal_interna.pedidos set estado='arquivado',resolvido_em=clock_timestamp(),resolvido_por=p_usuario where id=ped.id;
 return jsonb_build_object('codigo','OK');
 elsif p_acao='vincular' then
 if ped.estado='agendado' and ped.atendimento_id=p_atendimento then return jsonb_build_object('codigo','OK');end if;
 if ped.estado<>'pendente' then return jsonb_build_object('codigo','ESTADO_INVALIDO');end if;
 if not exists(select 1 from public.atendimentos a join public.pets pt on pt.id=a.pet_id join public.clientes cl on cl.id=pt.cliente_id join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=cl.id join mensageria_interna.clientes_unidades u on u.cliente_id=cl.id where a.id=p_atendimento and (u.empresa_id,u.unidade_id)=(cfg.empresa_id,cfg.unidade_id) and mensageria_interna.whatsapp_normalizar_br(cl.whatsapp)=ped.telefone and lower(btrim(pt.nome))=lower(ped.pet) and g.data_operacional between '2026-12-01' and '2026-12-31' and a.status not in ('cancelado','faltou')) then return jsonb_build_object('codigo','ATENDIMENTO_INCOMPATIVEL');end if;
 begin
 update natal_interna.pedidos set estado='agendado',atendimento_id=p_atendimento,resolvido_em=clock_timestamp(),resolvido_por=p_usuario where id=ped.id;
 exception when unique_violation then return jsonb_build_object('codigo','ATENDIMENTO_JA_VINCULADO');end;
 return jsonb_build_object('codigo','OK');
 end if;
 return jsonb_build_object('codigo','ACAO_INVALIDA');
end $$;
revoke all on function public.natal_2026_operador(uuid,text,uuid,uuid,integer) from public,anon,authenticated;
grant execute on function public.natal_2026_operador(uuid,text,uuid,uuid,integer) to service_role;
commit;
