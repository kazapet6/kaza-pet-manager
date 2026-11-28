alter table mensageria_interna.whatsapp_consentimentos drop constraint whatsapp_consentimentos_origem_check,
 add constraint whatsapp_consentimentos_origem_check check(origem in ('whatsapp','presencial','contrato','formulario','declaracao_titular'));
create table mensageria_interna.whatsapp_declaracoes_lote (
 id uuid primary key default gen_random_uuid(),
 empresa_id uuid not null,
 unidade_id uuid not null,
 declarado_em timestamptz not null default clock_timestamp(),
 declaracao text not null,
 clientes_declarados integer not null check(clientes_declarados>0),
 clientes_registrados integer not null check(clientes_registrados>=0 and clientes_registrados<=clientes_declarados),
 foreign key(empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id)
);
alter table mensageria_interna.whatsapp_declaracoes_lote enable row level security;
revoke all on mensageria_interna.whatsapp_declaracoes_lote from public,anon,authenticated,service_role;
