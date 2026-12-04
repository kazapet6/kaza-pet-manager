-- F08C: quitação agrupada de avulsos por PIX/dinheiro/outro.
-- Uma transação, um identificador de grupo, recibos comerciais de origem.
-- Cartão, carteira e ciclos exigem adaptador próprio; não simular meio de pagamento.
create table financeiro_interno.recebimentos_agrupados (
 id uuid primary key, escopo_id uuid not null references financeiro_interno.corte_comercial(escopo_id),
 cliente_id text not null references public.clientes(id), intencao jsonb not null, resultado jsonb not null,
 registrado_por uuid not null references auth.users(id), registrado_em timestamptz not null default clock_timestamp()
);
alter table financeiro_interno.recebimentos_agrupados enable row level security;
create trigger imutavel before update or delete on financeiro_interno.recebimentos_agrupados
 for each row execute function financeiro_interno.negar_mutacao();

create function financeiro_interno.receber_agrupado_f08c(p_escopo uuid,p_chave uuid,p_cliente text,p_conta uuid,p_forma text,p_data date,p_centavos bigint,p_selecao uuid[])
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid; corte timestamptz; g financeiro_interno.recebimentos_agrupados%rowtype; sel uuid[]; ids uuid[];
 intencao jsonb; b record; a public.atendimentos%rowtype; restante bigint; valor bigint; r jsonb;
 itens jsonb:='[]'; extra uuid; resultado jsonb; chave_item uuid;
begin
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 select ativado_em into corte from financeiro_interno.corte_comercial where escopo_id=p_escopo;
 if corte is null or p_chave is null or p_cliente is null or p_conta is null
 or p_forma is null or p_forma not in ('pix','dinheiro','outro') or p_centavos is null or p_centavos not between 1 and 1000000000000
 or p_data is null or p_data<(corte at time zone 'America/Sao_Paulo')::date or p_data>(clock_timestamp() at time zone 'America/Sao_Paulo')::date
 or (p_selecao is not null and (cardinality(p_selecao) not between 1 and 100 or array_position(p_selecao,null) is not null))
 then raise exception using errcode='22023',message='FINANCEIRO_GRUPO_INVALIDO'; end if;
 if p_selecao is not null then
 select array_agg(distinct x order by x) into sel from unnest(p_selecao) x;
 if cardinality(sel)<>cardinality(p_selecao) then raise exception using errcode='22023',message='FINANCEIRO_SELECAO_DUPLICADA'; end if; end if;
 intencao:=jsonb_build_object('cliente',p_cliente,'conta',p_conta,'forma',p_forma,'data',p_data,'centavos',p_centavos,'selecao',sel);
 -- Chave de agrupamento não pode ser reutilizada para intenção diferente.
 perform pg_advisory_xact_lock(hashtextextended('financeiro:grupo:'||p_chave::text,0));
 select * into g from financeiro_interno.recebimentos_agrupados where id=p_chave;
 if found then
 if g.escopo_id<>p_escopo or g.intencao<>intencao then raise exception using errcode='23505',message='FINANCEIRO_IDEMPOTENCIA_CONFLITANTE'; end if;
 return g.resultado||jsonb_build_object('reutilizado',true); end if;
 -- Selecionar e bloquear as linhas comerciais antes do escopo financeiro.
 -- Não adquirir novos locks comerciais depois do lock financeiro.
 select coalesce(array_agg(o.origem_id order by o.origem_id),'{}'::uuid[]) into ids
 from financeiro_interno.saldos_receber o where o.escopo_id=p_escopo and o.cliente_id=p_cliente and o.saldo_centavos>0
 and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data and (sel is null or o.id=any(sel)) and o.origem_tipo='atendimento';
 if cardinality(ids)>100 then raise exception using errcode='22023',message='FINANCEIRO_GRUPO_LIMITE'; end if;
 perform x.id from public.atendimentos x where x.id=any(ids) order by x.id for update nowait;
 perform id from financeiro_interno.escopos where id=p_escopo for update;
 u:=financeiro_interno.exigir_permissao(p_escopo,'receber.registrar');
 if not exists(select 1 from public.clientes where id=p_cliente)
 or not exists(select 1 from financeiro_interno.contas where id=p_conta and escopo_id=p_escopo and classificacao='disponivel' and natureza='ativo')
 then raise exception using errcode='22023',message='FINANCEIRO_CONTA_OU_CLIENTE_INVALIDO'; end if;
 -- FIFO global não pode saltar ciclos ou dívidas que surgiram durante os locks.
 if exists(select 1 from financeiro_interno.saldos_receber o where o.escopo_id=p_escopo and o.cliente_id=p_cliente and o.saldo_centavos>0
 and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data and (sel is null or o.id=any(sel))
 and (o.origem_tipo<>'atendimento' or not(o.origem_id=any(ids)))) then
 raise exception using errcode='55000',message='FINANCEIRO_GRUPO_REQUER_REVISAO'; end if;
 if sel is not null and (select count(*) from financeiro_interno.saldos_receber o where o.escopo_id=p_escopo and o.cliente_id=p_cliente
 and o.id=any(sel) and o.saldo_centavos>0 and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data)<>cardinality(sel)
 then raise exception using errcode='22023',message='FINANCEIRO_SELECAO_INVALIDA'; end if;
 restante:=p_centavos;
 for b in select * from financeiro_interno.saldos_receber o where o.escopo_id=p_escopo and o.cliente_id=p_cliente and o.saldo_centavos>0
 and (o.ocorrido_em at time zone 'America/Sao_Paulo')::date<=p_data and (sel is null or o.id=any(sel)) order by o.vencimento,o.ocorrido_em,o.id
 loop
 exit when restante=0;
 select * into strict a from public.atendimentos where id=b.origem_id;
 -- Não agrupar adicionais de pacote nem registros sem origem comercial válida.
 if a.status<>'concluido' or public.financeiro_pacote_045(a.id) is not null
 or not exists(select 1 from public.grupos_agendamento z where z.id=a.grupo_agendamento_id and z.cliente_id=p_cliente)
 then raise exception using errcode='55000',message='FINANCEIRO_GRUPO_ORIGEM_EM_REVISAO'; end if;
 valor:=least(restante,b.saldo_centavos)::bigint;
 chave_item:=gen_random_uuid();
 r:=financeiro_interno.receber_comercial_f04b(p_escopo,'atendimento',a.id,chave_item,valor,p_forma,p_data,p_conta);
 if r->>'status' is distinct from 'registrado' or r->>'financeiro' is distinct from 'registrado' or r->>'recebimentoFinanceiroId' is null
 then raise exception using errcode='55000',message='FINANCEIRO_GRUPO_BAIXA_COMERCIAL_FALHOU'; end if;
 itens:=itens||jsonb_build_array(jsonb_build_object('obrigacaoId',b.id,'atendimentoId',a.id,'recebimentoId',r->>'recebimentoFinanceiroId','centavos',valor::text));
 restante:=restante-valor;
 end loop;
 if jsonb_array_length(itens)=0 then raise exception using errcode='22023',message='FINANCEIRO_GRUPO_SEM_DIVIDAS'; end if;
 -- Excedente vira crédito livre, não é atribuído falsamente a um atendimento.
 if restante>0 then
 r:=financeiro_interno.receber_cliente(p_escopo,gen_random_uuid(),p_cliente,p_data,
 jsonb_build_array(jsonb_build_object('contaId',p_conta,'forma',p_forma,'centavos',restante)),0,array[]::uuid[]);
 if (r->>'creditoGerado')::bigint<>restante or (r->>'baixado')::bigint<>0 then raise exception 'FINANCEIRO_GRUPO_EXCEDENTE_INCONSISTENTE'; end if;
 extra:=(r->>'id')::uuid;
 end if;
 resultado:=jsonb_build_object('id',p_chave,'status','registrado','reutilizado',false,'bruto',p_centavos::text,'baixado',(p_centavos-restante)::text,
 'creditoGerado',restante::text,'creditoReciboId',extra,'itens',itens);
 insert into financeiro_interno.recebimentos_agrupados(id,escopo_id,cliente_id,intencao,resultado,registrado_por)
 values(p_chave,p_escopo,p_cliente,intencao,resultado,u);
 return resultado;
end
$$;

-- API somente de ações enumeradas; o cadastro de dívida nunca é público.
create function financeiro_interno.receber_operacoes_f08c(p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; u uuid; c text; q text; v_itens jsonb; v_contas jsonb; v_mais boolean; v_cursor text; sel uuid[]; g financeiro_interno.recebimentos_agrupados%rowtype; v_nome_recibo text; estornado boolean;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 if jsonb_typeof(p_dados) is distinct from 'object' then raise exception using errcode='22023',message='FINANCEIRO_DADOS_INVALIDOS'; end if;
 case p_acao
 when 'listar' then
 u:=financeiro_interno.exigir_permissao(s,'receber.consultar');
 q:=left(coalesce(btrim(p_dados->>'busca'),''),120);v_cursor:=p_dados->>'cursorCliente';
 with clientes as (
 select o.cliente_id,c.nome,sum(o.saldo_centavos) saldo,
 coalesce(sum(o.saldo_centavos) filter(where o.situacao='atrasada'),0) atraso,count(*) quantidade
 from financeiro_interno.saldos_receber o join public.clientes c on c.id=o.cliente_id
 where o.escopo_id=s and o.saldo_centavos>0 and (v_cursor is null or o.cliente_id>v_cursor)
 and (q='' or strpos(lower(c.nome),lower(q))>0 or strpos(lower(o.cliente_id),lower(q))>0)
 group by o.cliente_id,c.nome order by o.cliente_id limit 101
 ), numerados as(select x.*,row_number() over(order by cliente_id) rn from clientes x)
 select coalesce(jsonb_agg(jsonb_build_object('clienteId',cliente_id,'nome',nome,'saldo',saldo::text,'atraso',atraso::text,'quantidade',quantidade) order by cliente_id) filter(where rn<=100),'[]'::jsonb),count(*)>100 into v_itens,v_mais from numerados;
 return jsonb_build_object('itens',v_itens,'mais',v_mais);
 when 'detalhe' then
 u:=financeiro_interno.exigir_permissao(s,'receber.consultar');c:=p_dados->>'clienteId';
 if not exists(select 1 from public.clientes where id=c) then raise exception using errcode='22023',message='FINANCEIRO_CLIENTE_INVALIDO'; end if;
 if (select count(*) from financeiro_interno.saldos_receber where escopo_id=s and cliente_id=c and saldo_centavos>0)>100
 then raise exception using errcode='55000',message='FINANCEIRO_GRUPO_LIMITE'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'origem',o.origem_tipo,'vencimento',o.vencimento,'valor',o.centavos::text,'saldo',o.saldo_centavos::text,
 'situacao',o.situacao,'pet',p.nome,'agrupavel',o.origem_tipo='atendimento' and a.id is not null and a.status='concluido' and public.financeiro_pacote_045(a.id) is null)
 order by o.vencimento,o.ocorrido_em,o.id),'[]'::jsonb) into v_itens
 from financeiro_interno.saldos_receber o left join public.atendimentos a on o.origem_tipo='atendimento' and a.id=o.origem_id
 left join public.contrato_ciclos ci on o.origem_tipo='ciclo' and ci.id=o.origem_id
 left join public.contratos ct on ct.id=ci.contrato_id left join public.pets p on p.id=coalesce(a.pet_id,ct.pet_id)
 where o.escopo_id=s and o.cliente_id=c and o.saldo_centavos>0;
 return jsonb_build_object('clienteId',c,'itens',v_itens,'creditoLivre',coalesce((select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=c),0)::text);
 when 'contas' then
 u:=financeiro_interno.exigir_permissao(s,'receber.registrar');
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) order by nome,id),'[]'::jsonb) into v_contas
 from financeiro_interno.contas where escopo_id=s and natureza='ativo' and classificacao='disponivel';
 return jsonb_build_object('contas',v_contas);
 when 'recibo' then
 u:=financeiro_interno.exigir_permissao(s,'receber.consultar');
 select * into g from financeiro_interno.recebimentos_agrupados where escopo_id=s and id=(p_dados->>'id')::uuid;
 if not found then raise exception using errcode='22023',message='FINANCEIRO_RECIBO_INEXISTENTE'; end if;
 select x.nome into strict v_nome_recibo from public.clientes x where x.id=g.cliente_id;
 select coalesce(jsonb_agg(jsonb_build_object('obrigacaoId',b.id,'pet',p.nome,'vencimento',b.vencimento,'valor',i->>'centavos')
 order by ord),'[]'::jsonb) into v_itens
 from jsonb_array_elements(g.resultado->'itens') with ordinality as t(i,ord)
 join financeiro_interno.obrigacoes_receber b on b.id=(i->>'obrigacaoId')::uuid and b.escopo_id=s and b.cliente_id=g.cliente_id
 left join public.atendimentos a on a.id=b.origem_id left join public.pets p on p.id=a.pet_id;
 if jsonb_array_length(v_itens)<>jsonb_array_length(g.resultado->'itens') then raise exception 'FINANCEIRO_RECIBO_INCONSISTENTE'; end if;
 estornado:=exists(select 1 from financeiro_interno.estornos_recebimento e where e.escopo_id=s
 and (e.recebimento_id=(g.resultado->>'creditoReciboId')::uuid or e.recebimento_id in
 (select (x->>'recebimentoId')::uuid from jsonb_array_elements(g.resultado->'itens') x)));
 return jsonb_build_object('id',g.id,'cliente',v_nome_recibo,'dataEfetiva',g.intencao->>'data','forma',g.intencao->>'forma',
 'bruto',g.resultado->>'bruto','baixado',g.resultado->>'baixado','creditoGerado',g.resultado->>'creditoGerado','itens',v_itens,'possuiEstorno',estornado);
 when 'receber' then
 u:=financeiro_interno.exigir_permissao(s,'receber.registrar');
 if p_dados ? 'selecao' and jsonb_typeof(p_dados->'selecao') is distinct from 'null' then
 if jsonb_typeof(p_dados->'selecao') is distinct from 'array' then raise exception using errcode='22023',message='FINANCEIRO_SELECAO_INVALIDA'; end if;
 select coalesce(array_agg(x::uuid),'{}'::uuid[]) into sel from jsonb_array_elements_text(p_dados->'selecao') x;
 end if;
 return financeiro_interno.receber_agrupado_f08c(s,(p_dados->>'chave')::uuid,p_dados->>'clienteId',(p_dados->>'contaId')::uuid,p_dados->>'forma',(p_dados->>'data')::date,(p_dados->>'centavos')::bigint,sel);
 else raise exception using errcode='22023',message='FINANCEIRO_ACAO_NAO_SUPORTADA';
 end case;
end
$$;
create function public.financeiro_receber_f08c(p_acao text,p_dados jsonb)
returns jsonb language sql security invoker set search_path='' as $$
 select financeiro_interno.receber_operacoes_f08c(p_acao,p_dados)
$$;
revoke all on financeiro_interno.recebimentos_agrupados from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.receber_agrupado_f08c(uuid,uuid,text,uuid,text,date,bigint,uuid[]),financeiro_interno.receber_operacoes_f08c(text,jsonb),public.financeiro_receber_f08c(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.receber_operacoes_f08c(text,jsonb),public.financeiro_receber_f08c(text,jsonb) to authenticated;
