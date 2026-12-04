-- F07: fechamento e ajustes compensatórios, com prova administrativa vinculada.
-- A prova só pode ser criada pela futura fachada que verifica a senha; nenhuma
-- função pública ou grant para criá-la nesta candidata. Não usar fixture em produção.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente','obrigacao_pagar','pagamento_despesa','aporte','retirada','desconto','perdao','estorno_recebimento'));
alter table financeiro_interno.auditoria drop constraint auditoria_acao_check;
alter table financeiro_interno.auditoria add constraint auditoria_acao_check
 check(acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado','fornecedor.criado','categoria.criada','serie.criada','taxa.configurada','cartao.conciliado','periodo.fechado','periodo.reaberto','ajuste.solicitado','ajuste.executado'));

create table financeiro_interno.fechamentos (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 inicio date not null, fim date not null check(fim>=inicio),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id)
);
create table financeiro_interno.solicitacoes_ajuste (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 acao text not null check(acao in ('desconto','perdao','estorno_recebimento','reabrir_periodo','devolucao','cancelar_pacote')),
 alvo_id uuid not null, data_efetiva date not null, centavos bigint,
 justificativa text not null check(length(btrim(justificativa)) between 5 and 500),
 solicitado_por uuid not null references auth.users(id), solicitado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id),
 check((acao='reabrir_periodo' and centavos is null) or (acao<>'reabrir_periodo' and centavos is not null and centavos between 1 and 1000000000000))
);
create table financeiro_interno.provas_admin_f07 (
 id uuid primary key, escopo_id uuid not null, solicitacao_id uuid not null,
 aprovador_id uuid not null references auth.users(id),
 verificada_em timestamptz not null, expira_em timestamptz not null,
 foreign key(escopo_id,solicitacao_id) references financeiro_interno.solicitacoes_ajuste(escopo_id,id),
 check(expira_em>verificada_em and expira_em<=verificada_em+interval '5 minutes'),
 unique(escopo_id,solicitacao_id,id)
);
create table financeiro_interno.execucoes_ajuste (
 escopo_id uuid not null, solicitacao_id uuid not null, prova_id uuid not null,
 executado_por uuid not null references auth.users(id), executado_em timestamptz not null default clock_timestamp(),
 lancamento_id uuid,
 primary key(solicitacao_id), unique(prova_id),
 foreign key(escopo_id,solicitacao_id,prova_id) references financeiro_interno.provas_admin_f07(escopo_id,solicitacao_id,id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id)
);
create table financeiro_interno.reaberturas (
 escopo_id uuid not null, fechamento_id uuid not null, solicitacao_id uuid not null references financeiro_interno.execucoes_ajuste(solicitacao_id),
 registrado_em timestamptz not null default clock_timestamp(),
 primary key(fechamento_id),unique(solicitacao_id),
 foreign key(escopo_id,fechamento_id) references financeiro_interno.fechamentos(escopo_id,id)
);
create table financeiro_interno.baixas_ajuste (
 escopo_id uuid not null, cliente_id text not null, obrigacao_id uuid not null,
 solicitacao_id uuid primary key references financeiro_interno.execucoes_ajuste(solicitacao_id),
 centavos bigint not null check(centavos>0),
 foreign key(escopo_id,cliente_id,obrigacao_id) references financeiro_interno.obrigacoes_receber(escopo_id,cliente_id,id)
);
create table financeiro_interno.estornos_recebimento (
 escopo_id uuid not null, cliente_id text not null, recebimento_id uuid not null,
 solicitacao_id uuid primary key references financeiro_interno.execucoes_ajuste(solicitacao_id),
 unique(recebimento_id),
 foreign key(escopo_id,cliente_id,recebimento_id) references financeiro_interno.recebimentos_clientes(escopo_id,cliente_id,id)
);
do $acl$
declare t text;
begin
 foreach t in array array['fechamentos','solicitacoes_ajuste','provas_admin_f07','execucoes_ajuste','reaberturas','baixas_ajuste','estornos_recebimento'] loop
 execute format('alter table financeiro_interno.%I enable row level security',t);
 execute format('create trigger imutavel before update or delete on financeiro_interno.%I for each row execute function financeiro_interno.negar_mutacao()',t);
 end loop;
end
$acl$;

create or replace view financeiro_interno.saldos_receber with(security_invoker=true) as
select o.*,o.centavos-coalesce(b.baixado,0)-coalesce(a.baixado,0) as saldo_centavos,
 case when o.centavos=coalesce(b.baixado,0)+coalesce(a.baixado,0) then 'quitada'
 when o.vencimento<(clock_timestamp() at time zone 'America/Sao_Paulo')::date then 'atrasada' else 'pendente' end situacao
from financeiro_interno.obrigacoes_receber o
left join lateral (select sum(x.centavos) baixado from financeiro_interno.baixas_receber x
 where x.obrigacao_id=o.id and not exists(select 1 from financeiro_interno.estornos_recebimento e where e.recebimento_id=x.recebimento_id)) b on true
left join lateral (select sum(x.centavos) baixado from financeiro_interno.baixas_ajuste x where x.obrigacao_id=o.id) a on true;
-- Só estornos sem movimentação de carteira são admitidos nesta candidata;
-- portanto a carteira permanece íntegra sem recalcular créditos históricos.

create function financeiro_interno.bloquear_periodo_f07()
returns trigger language plpgsql set search_path='' as $$
begin
 perform id from financeiro_interno.escopos where id=new.escopo_id for update;
 if exists(select 1 from financeiro_interno.fechamentos f where f.escopo_id=new.escopo_id and new.data_efetiva between f.inicio and f.fim
  and not exists(select 1 from financeiro_interno.reaberturas r where r.fechamento_id=f.id))
 then raise exception using errcode='55000',message='FINANCEIRO_PERIODO_FECHADO'; end if;
 return new;
end
$$;
create trigger f07_periodo_fechado before insert on financeiro_interno.lancamentos
 for each row execute function financeiro_interno.bloquear_periodo_f07();

create function financeiro_interno.fechar_periodo_f07(p_escopo uuid,p_id uuid,p_inicio date,p_fim date)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; f financeiro_interno.fechamentos%rowtype; corte timestamptz;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 select * into f from financeiro_interno.fechamentos where id=p_id and escopo_id=p_escopo;
 if found then
 if (f.inicio,f.fim) is distinct from (p_inicio,p_fim) then raise exception using errcode='23505',message='FINANCEIRO_FECHAMENTO_CONFLITANTE'; end if;
 return f.id; end if;
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_inicio is null or p_fim is null or p_inicio<(corte at time zone 'America/Sao_Paulo')::date
 or p_fim<p_inicio or p_fim>=(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 or exists(select 1 from financeiro_interno.fechamentos x where x.escopo_id=p_escopo and x.inicio<=p_fim and x.fim>=p_inicio
  and not exists(select 1 from financeiro_interno.reaberturas r where r.fechamento_id=x.id))
 then raise exception using errcode='22023',message='FINANCEIRO_FECHAMENTO_INVALIDO'; end if;
 insert into financeiro_interno.fechamentos(id,escopo_id,inicio,fim,registrado_por) values(p_id,p_escopo,p_inicio,p_fim,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'periodo.fechado',p_id,jsonb_build_object('inicio',p_inicio,'fim',p_fim));
 return p_id;
end
$$;

create function financeiro_interno.solicitar_ajuste_f07(p_escopo uuid,p_id uuid,p_acao text,p_alvo uuid,p_data date,p_centavos bigint,p_motivo text)
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; r financeiro_interno.solicitacoes_ajuste%rowtype; corte timestamptz;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'ajustes.solicitar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'ajustes.solicitar');
 select * into r from financeiro_interno.solicitacoes_ajuste where id=p_id and escopo_id=p_escopo;
 if found then
 if (r.acao,r.alvo_id,r.data_efetiva,r.centavos,r.justificativa) is distinct from (p_acao,p_alvo,p_data,p_centavos,btrim(p_motivo))
 then raise exception using errcode='23505',message='FINANCEIRO_AJUSTE_CONFLITANTE'; end if;
 return r.id; end if;
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_data is null or p_data<(corte at time zone 'America/Sao_Paulo')::date or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 then raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_DATA_INVALIDA'; end if;
 insert into financeiro_interno.solicitacoes_ajuste(id,escopo_id,acao,alvo_id,data_efetiva,centavos,justificativa,solicitado_por)
 values(p_id,p_escopo,p_acao,p_alvo,p_data,p_centavos,btrim(p_motivo),u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'ajuste.solicitado',p_id,jsonb_build_object('acao',p_acao,'alvo',p_alvo,'motivo',p_motivo));
 return p_id;
end
$$;

create function financeiro_interno.executar_ajuste_f07(p_escopo uuid,p_solicitacao uuid,p_prova uuid)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; r financeiro_interno.solicitacoes_ajuste%rowtype; p financeiro_interno.provas_admin_f07%rowtype;
 x financeiro_interno.execucoes_ajuste%rowtype; o record; rec financeiro_interno.recebimentos_clientes%rowtype;
 ar uuid; contra uuid; lid uuid; n integer;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 select * into r from financeiro_interno.solicitacoes_ajuste where escopo_id=p_escopo and id=p_solicitacao;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_INEXISTENTE'; end if;
 select * into x from financeiro_interno.execucoes_ajuste where escopo_id=p_escopo and solicitacao_id=r.id;
 if found then
 if x.prova_id is distinct from p_prova or x.executado_por is distinct from u then raise exception using errcode='42501',message='FINANCEIRO_PROVA_INVALIDA'; end if;
 return jsonb_build_object('id',r.id,'reutilizado',true,'lancamento',x.lancamento_id); end if;
 select * into p from financeiro_interno.provas_admin_f07 where escopo_id=p_escopo and solicitacao_id=r.id and id=p_prova and aprovador_id=u
 and verificada_em>=r.solicitado_em and verificada_em<=clock_timestamp() and expira_em>clock_timestamp();
 if not found then raise exception using errcode='42501',message='FINANCEIRO_PROVA_INVALIDA'; end if;
 if r.acao='reabrir_periodo' then
 if not exists(select 1 from financeiro_interno.fechamentos f where f.escopo_id=p_escopo and f.id=r.alvo_id
  and not exists(select 1 from financeiro_interno.reaberturas z where z.fechamento_id=f.id))
 then raise exception using errcode='55000',message='FINANCEIRO_FECHAMENTO_INATIVO'; end if;
 insert into financeiro_interno.execucoes_ajuste(escopo_id,solicitacao_id,prova_id,executado_por) values(p_escopo,r.id,p.id,u);
 insert into financeiro_interno.reaberturas(escopo_id,fechamento_id,solicitacao_id) values(p_escopo,r.alvo_id,r.id);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'periodo.reaberto',r.alvo_id,jsonb_build_object('solicitacao',r.id,'justificativa',r.justificativa));
 return jsonb_build_object('id',r.id,'reutilizado',false);
 elsif r.acao in ('desconto','perdao') then
 select * into o from financeiro_interno.saldos_receber where escopo_id=p_escopo and id=r.alvo_id;
 if not found or o.origem_tipo<>'atendimento' or r.centavos>o.saldo_centavos
 or r.data_efetiva<(o.ocorrido_em at time zone 'America/Sao_Paulo')::date
 or (r.acao='perdao' and r.centavos<>o.saldo_centavos)
 then raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_SALDO_INVALIDO'; end if;
 ar:=financeiro_interno.conta_controle(p_escopo,'CONTAS_RECEBER','ativo','a_receber');
 contra:=financeiro_interno.conta_controle(p_escopo,case when r.acao='desconto' then 'DESCONTOS_CONCEDIDOS' else 'PERDAS_CREDITO' end,'despesa','resultado');
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,r.id,r.acao,r.id,r.data_efetiva,r.acao,jsonb_build_object('solicitacao',r.id,'motivo',r.justificativa),2,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 values(p_escopo,lid,1,contra,'D',r.centavos),(p_escopo,lid,2,ar,'C',r.centavos);
 insert into financeiro_interno.execucoes_ajuste(escopo_id,solicitacao_id,prova_id,executado_por,lancamento_id) values(p_escopo,r.id,p.id,u,lid);
 insert into financeiro_interno.baixas_ajuste(escopo_id,cliente_id,obrigacao_id,solicitacao_id,centavos) values(p_escopo,o.cliente_id,o.id,r.id,r.centavos);
 elsif r.acao='estorno_recebimento' then
 select * into rec from financeiro_interno.recebimentos_clientes where escopo_id=p_escopo and id=r.alvo_id;
 if not found or rec.credito_gerado<>0 or rec.credito_utilizado<>0 or rec.bruto_centavos<>r.centavos or r.data_efetiva<rec.data_efetiva
 or exists(select 1 from financeiro_interno.estornos_recebimento e where e.recebimento_id=rec.id)
 or exists(select 1 from financeiro_interno.vinculos_recebimento_comercial v where v.recebimento_id=rec.id)
 or exists(select 1 from financeiro_interno.baixas_receber b join financeiro_interno.obrigacoes_receber obrig on obrig.id=b.obrigacao_id where b.recebimento_id=rec.id and obrig.origem_tipo='ciclo')
 or exists(select 1 from financeiro_interno.recebimento_formas f where f.recebimento_id=rec.id and f.forma in ('debito','credito'))
 then raise exception using errcode='55000',message='FINANCEIRO_ESTORNO_COMPLEXO_REVISAR'; end if;
 select count(*) into n from financeiro_interno.partidas where lancamento_id=rec.lancamento_id;
 insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
 values(p_escopo,r.id,'estorno_recebimento',r.id,r.data_efetiva,'Estorno de registro',jsonb_build_object('solicitacao',r.id,'recebimento',rec.id,'motivo',r.justificativa),n,u) returning id into lid;
 insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
 select p_escopo,lid,ordem,conta_id,case when lado='D' then 'C' else 'D' end,centavos from financeiro_interno.partidas where lancamento_id=rec.lancamento_id;
 insert into financeiro_interno.execucoes_ajuste(escopo_id,solicitacao_id,prova_id,executado_por,lancamento_id) values(p_escopo,r.id,p.id,u,lid);
 insert into financeiro_interno.estornos_recebimento(escopo_id,cliente_id,recebimento_id,solicitacao_id) values(p_escopo,rec.cliente_id,rec.id,r.id);
 else
 -- Devolução e cancelamento de pacote precisam de validação operacional e crédito.
 raise exception using errcode='55000',message='FINANCEIRO_AJUSTE_PENDENTE_INTEGRACAO';
 end if;
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'ajuste.executado',r.id,jsonb_build_object('acao',r.acao,'justificativa',r.justificativa,'lancamento',lid));
 return jsonb_build_object('id',r.id,'reutilizado',false,'lancamento',lid);
end
$$;
revoke all on all tables in schema financeiro_interno from public,anon,authenticated,service_role;
revoke all on all functions in schema financeiro_interno from public,anon,authenticated,service_role;
