-- F08D: contas disponíveis e extrato gerencial, com transferência explícita.
-- Não equivale a extrato bancário real; inclui cartões contabilizados e
-- ainda não conciliados. Nenhuma integração externa ou saldo fictício.
create function financeiro_interno.caixa_operacoes_f08d(p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; u uuid; corte date; conta uuid; origem uuid; destino uuid; chave uuid; dia date; ini date; fim date;
 cursor_dia date; cursor_lanc uuid; v_itens jsonb; v_mais boolean; v_abertura numeric; v_fechamento numeric; v_resultado jsonb;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id,(ativado_em at time zone 'America/Sao_Paulo')::date into s,corte from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 if jsonb_typeof(p_dados) is distinct from 'object' then raise exception using errcode='22023',message='FINANCEIRO_DADOS_INVALIDOS'; end if;
 case p_acao
 when 'contas' then
  u:=financeiro_interno.exigir_permissao(s,'relatorios.consultar');
  select coalesce(jsonb_agg(jsonb_build_object('id',conta_id,'nome',nome,'saldo',saldo_centavos::text) order by nome,conta_id),'[]'::jsonb) into v_itens
  from financeiro_interno.saldos where escopo_id=s and natureza='ativo' and classificacao='disponivel';
  return jsonb_build_object('itens',v_itens,'abertura',corte);
 when 'extrato' then
  u:=financeiro_interno.exigir_permissao(s,'relatorios.consultar');
  conta:=(p_dados->>'contaId')::uuid;ini:=(p_dados->>'inicio')::date;fim:=(p_dados->>'fim')::date;
  cursor_dia:=(p_dados->>'cursorData')::date;cursor_lanc:=(p_dados->>'cursorLancamento')::uuid;
  if ini is null or fim is null or ini>fim or fim>(clock_timestamp() at time zone 'America/Sao_Paulo')::date or fim-ini>366
  or (cursor_dia is null)<>(cursor_lanc is null) or not exists(select 1 from financeiro_interno.contas where id=conta and escopo_id=s and natureza='ativo' and classificacao='disponivel')
  then raise exception using errcode='22023',message='FINANCEIRO_EXTRATO_INVALIDO'; end if;
  -- Saldo no início e fim do período independentemente de paginação.
  select coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end) filter(where l.data_efetiva<ini),0),
  coalesce(sum(case when p.lado='D' then p.centavos else -p.centavos end) filter(where l.data_efetiva<=fim),0)
  into v_abertura,v_fechamento from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id
  where p.escopo_id=s and p.conta_id=conta and l.data_efetiva<=fim;
  with movimentos as (
   select l.id,l.data_efetiva,l.descricao,l.origem_tipo,sum(case when p.lado='D' then p.centavos else -p.centavos end) valor
   from financeiro_interno.partidas p join financeiro_interno.lancamentos l on l.id=p.lancamento_id
   where p.escopo_id=s and p.conta_id=conta and l.data_efetiva between ini and fim
   and (cursor_dia is null or (l.data_efetiva,l.id)<(cursor_dia,cursor_lanc))
   group by l.id,l.data_efetiva,l.descricao,l.origem_tipo order by l.data_efetiva desc,l.id desc limit 101
  ), numerados as(select m.*,row_number() over(order by data_efetiva desc,id desc) rn from movimentos m)
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'data',data_efetiva,'descricao',descricao,'origem',origem_tipo,'valor',valor::text)
  order by data_efetiva desc,id desc) filter(where rn<=100),'[]'::jsonb),count(*)>100 into v_itens,v_mais from numerados;
  return jsonb_build_object('contaId',conta,'inicio',ini,'fim',fim,'saldoInicial',v_abertura::text,'saldoFinal',v_fechamento::text,'itens',v_itens,'mais',v_mais);
 when 'transferir' then
  u:=financeiro_interno.exigir_permissao(s,'caixa.transferir');
  origem:=(p_dados->>'origemId')::uuid;destino:=(p_dados->>'destinoId')::uuid;chave:=(p_dados->>'chave')::uuid;dia:=(p_dados->>'data')::date;
  if dia is null or dia<corte then raise exception using errcode='22023',message='FINANCEIRO_TRANSFERENCIA_ANTES_ABERTURA'; end if;
  v_resultado:=financeiro_interno.registrar_lancamento(s,chave,'transferencia',chave,dia,coalesce(nullif(btrim(p_dados->>'descricao'),''),'Transferência entre contas'),destino,origem,(p_dados->>'centavos')::bigint);
  return v_resultado||jsonb_build_object('status','registrado');
 else raise exception using errcode='22023',message='FINANCEIRO_ACAO_NAO_SUPORTADA';
 end case;
end
$$;
create function public.financeiro_caixa_f08d(p_acao text,p_dados jsonb)
returns jsonb language sql security invoker set search_path='' as $$
 select financeiro_interno.caixa_operacoes_f08d(p_acao,p_dados)
$$;
revoke all on function financeiro_interno.caixa_operacoes_f08d(text,jsonb),public.financeiro_caixa_f08d(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.caixa_operacoes_f08d(text,jsonb),public.financeiro_caixa_f08d(text,jsonb) to authenticated;
