-- F04G: cancelamento integrado de avulso com adiantamento não consumido.
-- Não transfere dinheiro externamente. Devolução registra saída já confirmada
-- pelo operador, somente para origem PIX/dinheiro; cartão fica em revisão.
alter table financeiro_interno.lancamentos drop constraint lancamentos_origem_tipo_check;
alter table financeiro_interno.lancamentos add constraint lancamentos_origem_tipo_check
 check(origem_tipo in ('saldo_inicial','transferencia','obrigacao_receber','recebimento_cliente','obrigacao_pagar','pagamento_despesa','aporte','retirada','desconto','perdao','estorno_recebimento','devolucao_adiantamento'));
alter table financeiro_interno.auditoria drop constraint auditoria_acao_check;
alter table financeiro_interno.auditoria add constraint auditoria_acao_check
 check(acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado','fornecedor.criado','categoria.criada','serie.criada','taxa.configurada','cartao.conciliado','periodo.fechado','periodo.reaberto','ajuste.solicitado','ajuste.executado','cobranca.rascunho','adiantamento.cancelado'));
create table financeiro_interno.cancelamentos_adiantamento(
 id uuid primary key,escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 cliente_id text not null references public.clientes(id),atendimento_id uuid not null references public.atendimentos(id),
 destino text not null check(destino in ('credito','devolucao')),
 data_efetiva date not null,centavos bigint not null check(centavos between 1 and 1000000000000),
 motivo text not null check(length(btrim(motivo)) between 5 and 500),conta_id uuid,lancamento_id uuid,
 intencao jsonb not null,registrado_por uuid not null references auth.users(id),registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,cliente_id,id),unique(escopo_id,atendimento_id),
 foreign key(escopo_id,conta_id) references financeiro_interno.contas(escopo_id,id),
 foreign key(escopo_id,lancamento_id) references financeiro_interno.lancamentos(escopo_id,id),
 check((destino='credito' and conta_id is null and lancamento_id is null) or (destino='devolucao' and conta_id is not null and lancamento_id is not null))
);
create table financeiro_interno.liberacoes_adiantamento(
 escopo_id uuid not null,cliente_id text not null,adiantamento_id uuid primary key,cancelamento_id uuid not null,
 foreign key(escopo_id,cliente_id,adiantamento_id) references financeiro_interno.adiantamentos_atendimento(escopo_id,cliente_id,id),
 foreign key(escopo_id,cliente_id,cancelamento_id) references financeiro_interno.cancelamentos_adiantamento(escopo_id,cliente_id,id)
);
alter table financeiro_interno.cancelamentos_adiantamento enable row level security;
alter table financeiro_interno.liberacoes_adiantamento enable row level security;
create trigger imutavel before update or delete on financeiro_interno.cancelamentos_adiantamento for each row execute function financeiro_interno.negar_mutacao();
create trigger imutavel before update or delete on financeiro_interno.liberacoes_adiantamento for each row execute function financeiro_interno.negar_mutacao();

create or replace view financeiro_interno.creditos_clientes with(security_invoker=true) as
select r.escopo_id,r.cliente_id,sum(r.credito_gerado)-sum(r.credito_utilizado)-
 coalesce((select sum(a.centavos) from financeiro_interno.adiantamentos_atendimento a
 where a.escopo_id=r.escopo_id and a.cliente_id=r.cliente_id
 and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento b where b.adiantamento_id=a.id)
 and not exists(select 1 from financeiro_interno.liberacoes_adiantamento l where l.adiantamento_id=a.id)),0)-
 coalesce((select sum(c.centavos) from financeiro_interno.cancelamentos_adiantamento c
 where c.escopo_id=r.escopo_id and c.cliente_id=r.cliente_id and c.destino='devolucao'),0) saldo_centavos
from financeiro_interno.recebimentos_clientes r group by r.escopo_id,r.cliente_id;

create function financeiro_interno.cancelar_avulso_adiantado_f04g(p_escopo uuid,p_chave uuid,p_atendimento uuid,p_esperado text,p_destino text,p_conta uuid,p_motivo text)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; a public.atendimentos%rowtype; c text; t bigint; lid uuid; pc uuid; i jsonb; x financeiro_interno.cancelamentos_adiantamento%rowtype; r jsonb;
 dia date:=(clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
 u:=financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 if p_chave is null or p_atendimento is null or p_esperado is null or p_destino is null or p_destino not in ('credito','devolucao')
 or coalesce(length(btrim(p_motivo)),0) not between 5 and 500 or (p_destino='credito' and p_conta is not null) or (p_destino='devolucao' and p_conta is null)
 then raise exception using errcode='22023',message='FINANCEIRO_CANCELAMENTO_INVALIDO'; end if;
 i:=jsonb_build_object('atendimento',p_atendimento,'esperado',p_esperado,'destino',p_destino,'conta',p_conta,'motivo',btrim(p_motivo));
 -- Mesma ordem da RPC de alteração de status de avulso.
 perform pg_advisory_xact_lock(hashtextextended('atendimento:status:'||p_atendimento::text,0));
 select * into strict a from public.atendimentos where id=p_atendimento for update;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'ajustes.aprovar');
 select * into x from financeiro_interno.cancelamentos_adiantamento where id=p_chave;
 if found then
 if x.escopo_id<>p_escopo or x.intencao<>i then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return jsonb_build_object('id',x.id,'status','cancelado','destino',x.destino,'centavos',x.centavos::text,'reutilizado',true); end if;
 if a.status<>p_esperado or a.status not in ('agendado','confirmado','recebido','em_atendimento','aguardando_retirada','aguardando_entrega')
 or public.financeiro_pacote_045(a.id) is not null or exists(select 1 from financeiro_interno.obrigacoes_receber o where o.escopo_id=p_escopo and o.origem_tipo='atendimento' and o.origem_id=a.id)
 or exists(select 1 from public.atendimento_recebimentos z where z.atendimento_id=a.id and not exists(select 1 from financeiro_interno.recebimentos_capturados f where f.escopo_id=p_escopo and f.origem_tipo='atendimento' and f.origem_id=z.id))
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_EM_REVISAO'; end if;
 select cliente_id into strict c from public.grupos_agendamento where id=a.grupo_agendamento_id;
 if exists(select 1 from financeiro_interno.adiantamentos_atendimento z where z.escopo_id=p_escopo and z.atendimento_id=a.id and (z.cliente_id<>c or exists(select 1 from financeiro_interno.aplicacoes_adiantamento q where q.adiantamento_id=z.id)))
 then raise exception using errcode='55000',message='FINANCEIRO_ADIANTAMENTO_INCONSISTENTE'; end if;
 select coalesce(sum(z.centavos),0)::bigint into t from financeiro_interno.adiantamentos_atendimento z where z.escopo_id=p_escopo and z.atendimento_id=a.id and not exists(select 1 from financeiro_interno.liberacoes_adiantamento l where l.adiantamento_id=z.id);
 if t not between 1 and 1000000000000 or t<>coalesce((select sum(valor)*100 from public.atendimento_recebimentos where atendimento_id=a.id),0)
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_SALDO_INVALIDO'; end if;
 if p_destino='devolucao' then
  if not exists(select 1 from financeiro_interno.contas where id=p_conta and escopo_id=p_escopo and classificacao='disponivel')
  or exists(select 1 from financeiro_interno.adiantamentos_atendimento z join financeiro_interno.recebimento_formas f on f.recebimento_id=z.recebimento_id
   where z.escopo_id=p_escopo and z.atendimento_id=a.id and f.forma not in ('pix','dinheiro'))
  then raise exception using errcode='55000',message='FINANCEIRO_DEVOLUCAO_FORMA_EM_REVISAO'; end if;
  pc:=financeiro_interno.conta_controle(p_escopo,'CREDITO_CLIENTES','passivo','credito_cliente');
  insert into financeiro_interno.lancamentos(escopo_id,chave_idempotencia,origem_tipo,origem_id,data_efetiva,descricao,intencao,quantidade_partidas,registrado_por)
  values(p_escopo,p_chave,'devolucao_adiantamento',p_chave,dia,'Devolução confirmada de adiantamento',i,2,u) returning id into lid;
  insert into financeiro_interno.partidas(escopo_id,lancamento_id,ordem,conta_id,lado,centavos)
  values(p_escopo,lid,1,pc,'D',t),(p_escopo,lid,2,p_conta,'C',t);
 end if;
 insert into financeiro_interno.cancelamentos_adiantamento(id,escopo_id,cliente_id,atendimento_id,destino,data_efetiva,centavos,motivo,conta_id,lancamento_id,intencao,registrado_por)
 values(p_chave,p_escopo,c,a.id,p_destino,dia,t,btrim(p_motivo),p_conta,lid,i,u);
 insert into financeiro_interno.liberacoes_adiantamento(escopo_id,cliente_id,adiantamento_id,cancelamento_id)
 select p_escopo,c,z.id,p_chave from financeiro_interno.adiantamentos_atendimento z where z.escopo_id=p_escopo and z.atendimento_id=a.id;
 r:=public.alterar_status_atendimento_com_creditos(jsonb_build_object('atendimentoId',a.id,'usuarioId',u,'statusEsperado',p_esperado,'acao','cancelar'));
 if r->>'status' is distinct from 'atualizado' or r->>'statusAtual' is distinct from 'cancelado' then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_COMERCIAL_FALHOU'; end if;
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes) values(p_escopo,u,'adiantamento.cancelado',p_chave,i||jsonb_build_object('centavos',t,'lancamento',lid));
 return jsonb_build_object('id',p_chave,'status','cancelado','destino',p_destino,'centavos',t::text,'reutilizado',false);
end
$$;
revoke all on financeiro_interno.cancelamentos_adiantamento,financeiro_interno.liberacoes_adiantamento from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.cancelar_avulso_adiantado_f04g(uuid,uuid,uuid,text,text,uuid,text) from public,anon,authenticated,service_role;

create or replace function financeiro_interno.proteger_estado_f04e()
returns trigger language plpgsql security definer set search_path='' as $$
declare s uuid;
begin
 select escopo_id into s from financeiro_interno.integridade_comercial;
 if s is null or old.status is not distinct from new.status then return new; end if;
 if old.status='cancelado' and exists(select 1 from financeiro_interno.cancelamentos_adiantamento c where c.escopo_id=s and c.atendimento_id=old.id) then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_LIQUIDADO_NAO_REABRIR'; end if;
 if old.status='concluido' and new.status<>'concluido'
 and exists(select 1 from financeiro_interno.obrigacoes_receber o where o.escopo_id=s and o.origem_tipo='atendimento' and o.origem_id=old.id)
 then raise exception using errcode='55000',message='FINANCEIRO_REVERSAO_EXIGE_AJUSTE_INTEGRADO'; end if;
 if new.status in ('cancelado','faltou') and exists(
 select 1 from financeiro_interno.adiantamentos_atendimento a where a.escopo_id=s and a.atendimento_id=old.id
 and not exists(select 1 from financeiro_interno.aplicacoes_adiantamento z where z.adiantamento_id=a.id)
 and not exists(select 1 from financeiro_interno.liberacoes_adiantamento l where l.adiantamento_id=a.id))
 then raise exception using errcode='55000',message='FINANCEIRO_CANCELAMENTO_EXIGE_TRATAR_ADIANTAMENTO'; end if;
 return new;
end
$$;

create or replace function financeiro_interno.painel_f08(p_inicio date,p_fim date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; corte date; hoje date:=(statement_timestamp() at time zone 'America/Sao_Paulo')::date;
 v jsonb; v_receber numeric; v_atraso numeric; v_pagar numeric; v_previsto numeric; v_credito numeric; v_adiantamento numeric;
 v_devolvido numeric; v_bruto numeric; v_taxas numeric; v_estornos numeric; v_pago numeric; v_disponivel numeric;
 v_receita numeric; v_despesa numeric; v_diferida numeric; v_series jsonb; v_cat jsonb; v_a_conciliar numeric;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id,(ativado_em at time zone 'America/Sao_Paulo')::date into s,corte from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 perform financeiro_interno.exigir_permissao(s,'relatorios.consultar');
 if p_inicio is null or p_fim is null or p_inicio>p_fim or p_fim>hoje or p_fim-p_inicio>366 then
 raise exception using errcode='22023',message='FINANCEIRO_PERIODO_INVALIDO'; end if;
 -- Um mês pode começar antes do corte; os dados continuam prospectivos.
 select coalesce(sum(bruto_centavos),0) into v_bruto from financeiro_interno.recebimentos_clientes where escopo_id=s and data_efetiva between p_inicio and p_fim;
 select coalesce(sum(f.taxa_centavos),0) into v_taxas from financeiro_interno.recebimento_formas f join financeiro_interno.recebimentos_clientes r on r.id=f.recebimento_id
 where r.escopo_id=s and r.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(r.bruto_centavos),0) into v_estornos from financeiro_interno.estornos_recebimento e join financeiro_interno.recebimentos_clientes r on r.id=e.recebimento_id
 join financeiro_interno.solicitacoes_ajuste a on a.id=e.solicitacao_id where e.escopo_id=s and a.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(centavos),0) into v_devolvido from financeiro_interno.cancelamentos_adiantamento
 where escopo_id=s and destino='devolucao' and data_efetiva between p_inicio and p_fim;
 select coalesce(sum(centavos),0) into v_pago from financeiro_interno.pagamentos_despesa where escopo_id=s and data_efetiva between p_inicio and p_fim;
 select coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end),0) into v_disponivel
 from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and c.classificacao='disponivel' and l.data_efetiva<=p_fim;
 -- Posição na data final: não usar saldos atuais para período passado.
 with saldos as (
 select o.vencimento,o.centavos-
 coalesce((select sum(b.centavos) from financeiro_interno.baixas_receber b join financeiro_interno.recebimentos_clientes r on r.id=b.recebimento_id
  where b.obrigacao_id=o.id and r.data_efetiva<=p_fim and not exists(select 1 from financeiro_interno.estornos_recebimento e join financeiro_interno.solicitacoes_ajuste a on a.id=e.solicitacao_id
   where e.recebimento_id=r.id and a.data_efetiva<=p_fim)),0)-
 coalesce((select sum(b.centavos) from financeiro_interno.baixas_ajuste b join financeiro_interno.solicitacoes_ajuste a on a.id=b.solicitacao_id where b.obrigacao_id=o.id and a.data_efetiva<=p_fim),0) saldo
 from financeiro_interno.obrigacoes_receber o where o.escopo_id=s and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_fim
 )
 select coalesce(sum(saldo),0),coalesce(sum(saldo) filter(where vencimento<p_fim),0) into v_receber,v_atraso from saldos;
 select coalesce(sum(d.centavos-coalesce((select sum(p.centavos) from financeiro_interno.pagamentos_despesa p where p.despesa_id=d.id and p.data_efetiva<=p_fim),0)),0)
 into v_pagar from financeiro_interno.despesas d where d.escopo_id=s and d.competencia<=p_fim;
 -- Projeção corrente (não reconstrói previsões conhecidas no passado).
 select coalesce(sum(saldo_centavos),0) into v_previsto from financeiro_interno.saldos_pagar
 where escopo_id=s and vencimento>hoje and vencimento<=hoje+30;
 select coalesce(sum(credito_gerado-credito_utilizado),0) into v_credito from financeiro_interno.recebimentos_clientes where escopo_id=s and data_efetiva<=p_fim;
 select coalesce(sum(a.centavos),0) into v_adiantamento from financeiro_interno.adiantamentos_atendimento a
 join financeiro_interno.recebimentos_clientes r on r.id=a.recebimento_id
 where a.escopo_id=s and r.data_efetiva<=p_fim and not exists(
  select 1 from financeiro_interno.aplicacoes_adiantamento z join financeiro_interno.recebimentos_clientes x on x.id=z.recebimento_aplicacao_id
  where z.adiantamento_id=a.id and x.data_efetiva<=p_fim)
 and not exists(select 1 from financeiro_interno.liberacoes_adiantamento l join financeiro_interno.cancelamentos_adiantamento c on c.id=l.cancelamento_id where l.adiantamento_id=a.id and c.data_efetiva<=p_fim);
 v_credito:=v_credito-v_adiantamento-coalesce((select sum(centavos) from financeiro_interno.cancelamentos_adiantamento where escopo_id=s and destino='devolucao' and data_efetiva<=p_fim),0);
 select coalesce(sum(liquido_centavos),0) into v_a_conciliar from financeiro_interno.cartoes_pendentes
 where escopo_id=s and data_efetiva<=p_fim and (data_liquidacao is null or data_liquidacao>p_fim);
 select coalesce(sum(case when p.lado='C' then p.centavos else -p.centavos end) filter(where c.natureza='receita'),0),
 coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end) filter(where c.natureza='despesa'),0)
 into v_receita,v_despesa from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and l.data_efetiva between p_inicio and p_fim;
 select coalesce(sum(case when p.lado='C' then p.centavos else -p.centavos end),0) into v_diferida
 from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id join financeiro_interno.contas c on c.id=p.conta_id
 where p.escopo_id=s and c.classificacao='receita_diferida' and l.data_efetiva<=p_fim;
 select coalesce(jsonb_agg(jsonb_build_object('mes',mes,'entradas',entradas::text,'saidas',saidas::text) order by mes),'[]'::jsonb) into v_series from (
 select to_char(m,'YYYY-MM') mes,
 coalesce((select sum(r.bruto_centavos) from financeiro_interno.recebimentos_clientes r where r.escopo_id=s and r.data_efetiva between p_inicio and p_fim and date_trunc('month',r.data_efetiva::timestamp)=m),0) entradas,
 coalesce((select sum(p.centavos) from financeiro_interno.pagamentos_despesa p where p.escopo_id=s and p.data_efetiva between p_inicio and p_fim and date_trunc('month',p.data_efetiva::timestamp)=m),0) saidas
 from generate_series(date_trunc('month',p_inicio::timestamp),date_trunc('month',p_fim::timestamp),interval '1 month') m
 ) q;
 select coalesce(jsonb_agg(jsonb_build_object('categoria',nome,'centavos',total::text) order by total desc,nome),'[]'::jsonb) into v_cat from (
 select c.nome,sum(p.centavos) total from financeiro_interno.pagamentos_despesa p join financeiro_interno.despesas d on d.id=p.despesa_id
 join financeiro_interno.categorias_despesa c on c.id=d.categoria_id where p.escopo_id=s and p.data_efetiva between p_inicio and p_fim group by c.nome
 ) q;
 return jsonb_build_object('inicio',p_inicio,'fim',p_fim,'abertura',corte,'bruto',v_bruto::text,'taxas',v_taxas::text,'estornos',v_estornos::text,
 'devolucoes',v_devolvido::text,'liquido', (v_bruto-v_taxas-v_estornos-v_devolvido)::text,'despesasPagas',v_pago::text,'resultadoCaixa',(v_bruto-v_taxas-v_estornos-v_devolvido-v_pago)::text,
 'saldoGerencial',v_disponivel::text,'receber',v_receber::text,'atrasado',v_atraso::text,'pagar',v_pagar::text,'previsto30Dias',v_previsto::text,
 'creditoClientes',v_credito::text,'adiantamentosClientes',v_adiantamento::text,'cartaoAConciliar',v_a_conciliar::text,'receitaCompetencia',v_receita::text,'despesaCompetencia',v_despesa::text,
 'resultadoCompetencia',(v_receita-v_despesa)::text,'receitaDiferida',v_diferida::text,'serie',v_series,'categorias',v_cat,
 'dreParcial',true);
end
$$;



create or replace function financeiro_interno.recibo_f09(p_recebimento uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; r financeiro_interno.recebimentos_clientes%rowtype; nome text; formas jsonb; baixas jsonb; estornado boolean; reservado bigint; aplicado bigint; disponivel bigint; destino text;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 perform financeiro_interno.exigir_permissao(s,'receber.consultar');
 select * into r from financeiro_interno.recebimentos_clientes where escopo_id=s and id=p_recebimento;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_RECIBO_INEXISTENTE'; end if;
 select c.nome into strict nome from public.clientes c where c.id=r.cliente_id;
 select coalesce(jsonb_agg(jsonb_build_object('forma',f.forma,'valor',f.centavos::text) order by f.ordem),'[]'::jsonb) into formas
 from financeiro_interno.recebimento_formas f where f.recebimento_id=r.id;
 select coalesce(jsonb_agg(jsonb_build_object('origem',o.origem_tipo,'vencimento',o.vencimento,'valor',b.centavos::text) order by o.vencimento,o.id),'[]'::jsonb) into baixas
 from financeiro_interno.baixas_receber b join financeiro_interno.obrigacoes_receber o on o.id=b.obrigacao_id where b.recebimento_id=r.id;
 estornado:=exists(select 1 from financeiro_interno.estornos_recebimento where recebimento_id=r.id);
 select coalesce(sum(centavos),0)::bigint into reservado from financeiro_interno.adiantamentos_atendimento where recebimento_id=r.id;
 select coalesce(sum(a.centavos),0)::bigint into aplicado from financeiro_interno.aplicacoes_adiantamento z
 join financeiro_interno.adiantamentos_atendimento a on a.id=z.adiantamento_id where z.recebimento_aplicacao_id=r.id;
 select c.destino into destino from financeiro_interno.adiantamentos_atendimento a
 join financeiro_interno.liberacoes_adiantamento l on l.adiantamento_id=a.id
 join financeiro_interno.cancelamentos_adiantamento c on c.id=l.cancelamento_id where a.recebimento_id=r.id;
 disponivel:=r.credito_gerado-reservado;
 return jsonb_build_object('reciboId',r.id,'dataEfetiva',r.data_efetiva,'cliente',nome,
 'bruto',r.bruto_centavos::text,'creditoUtilizado',(r.credito_utilizado-aplicado)::text,'creditoGerado',disponivel::text,'adiantamentoReservado',reservado::text,'adiantamentoAplicado',aplicado::text,'destinoAdiantamento',destino,'baixado',r.baixado_centavos::text,
 'formas',formas,'baixas',baixas,'estornado',estornado);
end
$$;

-- Créditos liberados hoje não podem quitar dívida com data efetiva anterior
-- à liberação. Conservador: revisar movimentos retroativos se houver qualquer
-- cancelamento de adiantamento posterior para o tutor.
create function financeiro_interno.proteger_credito_retroativo_f04g()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.credito_utilizado>0 and exists(select 1 from financeiro_interno.cancelamentos_adiantamento c
 where c.escopo_id=new.escopo_id and c.cliente_id=new.cliente_id and c.data_efetiva>new.data_efetiva)
 then raise exception using errcode='22023',message='FINANCEIRO_CREDITO_RETROATIVO_EM_REVISAO'; end if;
 return new;
end
$$;
create trigger f04g_credito_retroativo before insert on financeiro_interno.recebimentos_clientes
 for each row execute function financeiro_interno.proteger_credito_retroativo_f04g();
revoke all on function financeiro_interno.proteger_credito_retroativo_f04g() from public,anon,authenticated,service_role;
