-- F09: recibo privado, simulação de encargos e prévia de cobrança.
-- Sem cron, token Meta, envio, ou ativação automática de cobrança.
alter table financeiro_interno.auditoria drop constraint auditoria_acao_check;
alter table financeiro_interno.auditoria add constraint auditoria_acao_check
 check(acao in ('conta.criada','permissao.concedida','permissao.revogada','lancamento.registrado','fornecedor.criado','categoria.criada','serie.criada','taxa.configurada','cartao.conciliado','periodo.fechado','periodo.reaberto','ajuste.solicitado','ajuste.executado','cobranca.rascunho'));

create table financeiro_interno.cobranca_configuracoes (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.escopos(id),
 multa_bps integer not null default 0 check(multa_bps between 0 and 10000),
 juros_mes_bps integer not null default 0 check(juros_mes_bps between 0 and 10000),
 intervalos integer[] not null,
 ativa boolean not null default false check(not ativa),
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp(),
 unique(escopo_id,id)
);
alter table financeiro_interno.cobranca_configuracoes enable row level security;
create trigger imutavel before update or delete on financeiro_interno.cobranca_configuracoes for each row execute function financeiro_interno.negar_mutacao();
-- Valores e intervalos são somente rascunhos de simulação, sem efeitos no saldo devedor.
create function financeiro_interno.salvar_rascunho_cobranca_f09(p_escopo uuid,p_id uuid,p_multa integer,p_juros integer,p_intervalos integer[])
returns uuid language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; r financeiro_interno.cobranca_configuracoes%rowtype; v int[];
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 if p_intervalos is null or cardinality(p_intervalos) not between 1 and 12 or array_position(p_intervalos,null) is not null
 or exists(select 1 from unnest(p_intervalos) x where x not between 1 and 365)
 or p_multa is null or p_juros is null then raise exception using errcode='22023',message='FINANCEIRO_REGUA_INVALIDA'; end if;
 select array_agg(distinct x order by x) into v from unnest(p_intervalos) x;
 if cardinality(v)<>cardinality(p_intervalos) then raise exception using errcode='22023',message='FINANCEIRO_REGUA_DUPLICADA'; end if;
 select * into r from financeiro_interno.cobranca_configuracoes where escopo_id=p_escopo and id=p_id;
 if found then
 if (r.multa_bps,r.juros_mes_bps,r.intervalos) is distinct from (p_multa,p_juros,v)
 then raise exception using errcode='23505',message='FINANCEIRO_CONFIGURACAO_CONFLITANTE'; end if;
 return r.id; end if;
 insert into financeiro_interno.cobranca_configuracoes(id,escopo_id,multa_bps,juros_mes_bps,intervalos,registrado_por)
 values(p_id,p_escopo,p_multa,p_juros,v,u);
 insert into financeiro_interno.auditoria(escopo_id,ator_id,acao,alvo_id,detalhes)
 values(p_escopo,u,'cobranca.rascunho',p_id,jsonb_build_object('multaBps',p_multa,'jurosBps',p_juros,'intervalos',v,'ativa',false));
 return p_id;
end
$$;
-- Juros simples, proporcionalidade de 30 dias, multa única. Simulação sobre
-- principal em aberto, não contabilizar automaticamente nem capitalizar juros.
create function financeiro_interno.simular_encargos_f09(p_principal bigint,p_dias integer,p_multa integer,p_juros integer)
returns jsonb language plpgsql immutable set search_path='' as $$
declare m numeric; j numeric;
begin
 if p_principal is null or p_principal not between 0 and 1000000000000 or p_dias is null or p_dias not between 0 and 36500
 or p_multa is null or p_multa not between 0 and 10000 or p_juros is null or p_juros not between 0 and 10000
 then raise exception using errcode='22023',message='FINANCEIRO_ENCARGOS_INVALIDOS'; end if;
 m:=case when p_dias=0 then 0 else round(p_principal::numeric*p_multa/10000) end;
 j:=round(p_principal::numeric*p_juros*p_dias/300000);
 return jsonb_build_object('principal',p_principal,'multa',m,'juros',j,'total',p_principal+m+j,'simulacao',true);
end
$$;

-- Prévia somente no dia previsto pela régua, agrupada por tutor. Se a dívida
-- foi quitada/perdoada/estornada, o saldo atual é reavaliado a cada consulta.
-- Não é fila de envio: futura integração exige consentimento atual, telefone,
-- template aprovado, deduplicação por episódio de atraso e reserva atômica.
create function financeiro_interno.previa_cobranca_f09(p_escopo uuid,p_config uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg financeiro_interno.cobranca_configuracoes%rowtype; hoje date:=(statement_timestamp() at time zone 'America/Sao_Paulo')::date; v jsonb;
begin
 perform financeiro_interno.exigir_permissao(p_escopo,'receber.consultar');
 perform financeiro_interno.exigir_permissao(p_escopo,'contas.gerir');
 select * into strict cfg from financeiro_interno.cobranca_configuracoes where escopo_id=p_escopo and id=p_config;
 with devedores as (
 select cliente_id,sum(saldo_centavos) principal,max(hoje-vencimento) dias
 from financeiro_interno.saldos_receber where escopo_id=p_escopo and saldo_centavos>0 and vencimento<hoje
 group by cliente_id
 )
 select coalesce(jsonb_agg(jsonb_build_object('clienteId',cliente_id,'principal',principal::text,'dias',dias) order by cliente_id),'[]'::jsonb)
 into v from devedores where dias=any(cfg.intervalos);
 return jsonb_build_object('ativa',false,'simulacao',true,'data',hoje,'candidatos',v);
end
$$;

-- Recibo digital de um recebimento, inclusive histórico de estorno. Nunca
-- retorna telefone, CPF, endereço ou credencial. Sem URL pública ou envio.
create function financeiro_interno.recibo_f09(p_recebimento uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; r financeiro_interno.recebimentos_clientes%rowtype; nome text; formas jsonb; baixas jsonb; estornado boolean;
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
 return jsonb_build_object('reciboId',r.id,'dataEfetiva',r.data_efetiva,'cliente',nome,
 'bruto',r.bruto_centavos::text,'creditoUtilizado',r.credito_utilizado::text,'creditoGerado',r.credito_gerado::text,'baixado',r.baixado_centavos::text,
 'formas',formas,'baixas',baixas,'estornado',estornado);
end
$$;
create function public.financeiro_recibo_f09(p_recebimento uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
 select financeiro_interno.recibo_f09(p_recebimento)
$$;
revoke all on financeiro_interno.cobranca_configuracoes from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.salvar_rascunho_cobranca_f09(uuid,uuid,integer,integer,integer[]),financeiro_interno.simular_encargos_f09(bigint,integer,integer,integer),financeiro_interno.previa_cobranca_f09(uuid,uuid),financeiro_interno.recibo_f09(uuid),public.financeiro_recibo_f09(uuid) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.recibo_f09(uuid),public.financeiro_recibo_f09(uuid) to authenticated;
