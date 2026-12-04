-- F08B: fachada operacional de despesas, restrita a HML até homologação.
-- Nenhum acesso direto ao livro. Valores e permissões validados pelas funções F05.
-- As ações de leitura e escrita são explicitamente enumeradas.
create function financeiro_interno.despesas_operacoes_f08b(p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; u uuid; v_id uuid; v_q text; v_estado text; v_cursor_dia date; v_cursor_id uuid;
 v_itens jsonb; v_fornecedores jsonb; v_categorias jsonb; v_contas jsonb; v_mais boolean;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 if jsonb_typeof(p_dados) is distinct from 'object' then raise exception using errcode='22023',message='FINANCEIRO_DADOS_INVALIDOS'; end if;
 case p_acao
 when 'listar' then
  u:=financeiro_interno.exigir_permissao(s,'pagar.consultar');
  v_q:=left(coalesce(btrim(p_dados->>'busca'),''),120);
  v_estado:=coalesce(p_dados->>'situacao','abertas');
  if v_estado not in ('abertas','todas','pagas','atrasadas') then raise exception using errcode='22023',message='FINANCEIRO_FILTRO_INVALIDO'; end if;
  v_cursor_dia:=(p_dados->>'cursorVencimento')::date;
  v_cursor_id:=(p_dados->>'cursorId')::uuid;
  if (v_cursor_dia is null)<>(v_cursor_id is null) then raise exception using errcode='22023',message='FINANCEIRO_CURSOR_INVALIDO'; end if;
  -- Ordenação estável e cursor; não mascarar registros além da página.
  with encontrados as (
   select d.id,d.descricao,d.vencimento,d.competencia,d.centavos,d.saldo_centavos,d.situacao,
    f.nome fornecedor,c.nome categoria,d.serie_id,d.parcela
   from financeiro_interno.saldos_pagar d join financeiro_interno.fornecedores f on f.id=d.fornecedor_id
   join financeiro_interno.categorias_despesa c on c.id=d.categoria_id
   where d.escopo_id=s
    and (v_estado='todas' or (v_estado='abertas' and d.saldo_centavos>0) or (v_estado='pagas' and d.situacao='paga')
     or (v_estado='atrasadas' and d.situacao='atrasada'))
    and (v_q='' or strpos(lower(d.descricao),lower(v_q))>0 or strpos(lower(f.nome),lower(v_q))>0 or strpos(lower(c.nome),lower(v_q))>0)
    and (v_cursor_dia is null or (d.vencimento,d.id)>(v_cursor_dia,v_cursor_id))
   order by d.vencimento,d.id limit 101
  ), numerados as (select e.*,row_number() over(order by vencimento,id) rn from encontrados e)
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'descricao',descricao,'vencimento',vencimento,'competencia',competencia,
    'valor',centavos::text,'saldo',saldo_centavos::text,'situacao',situacao,'fornecedor',fornecedor,'categoria',categoria,
    'serieId',serie_id,'parcela',parcela) order by vencimento,id) filter(where rn<=100),'[]'::jsonb),count(*)>100
  into v_itens,v_mais from numerados;
  return jsonb_build_object('itens',v_itens,'mais',v_mais);
 when 'opcoes' then
  u:=financeiro_interno.exigir_permissao(s,'pagar.registrar');
  -- Limite explícito: se ultrapassado, exigir pesquisa paginada antes de operar.
  if (select count(*) from financeiro_interno.fornecedores where escopo_id=s)>500
   or (select count(*) from financeiro_interno.categorias_despesa where escopo_id=s)>500
   or (select count(*) from financeiro_interno.contas where escopo_id=s and classificacao='disponivel')>100
   then raise exception using errcode='55000',message='FINANCEIRO_CATALOGO_REQUER_PAGINACAO'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) order by nome,id),'[]'::jsonb) into v_fornecedores
   from financeiro_interno.fornecedores where escopo_id=s;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) order by nome,id),'[]'::jsonb) into v_categorias
   from financeiro_interno.categorias_despesa where escopo_id=s;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) order by nome,id),'[]'::jsonb) into v_contas
   from financeiro_interno.contas where escopo_id=s and classificacao='disponivel';
  return jsonb_build_object('fornecedores',v_fornecedores,'categorias',v_categorias,'contas',v_contas);
 when 'fornecedor' then
  u:=financeiro_interno.exigir_permissao(s,'pagar.registrar');
  v_id:=financeiro_interno.criar_fornecedor_f05(s,(p_dados->>'id')::uuid,p_dados->>'nome',nullif(p_dados->>'documento',''));
 when 'despesa' then
  u:=financeiro_interno.exigir_permissao(s,'pagar.registrar');
  v_id:=financeiro_interno.criar_despesa_f05(s,(p_dados->>'chave')::uuid,(p_dados->>'fornecedorId')::uuid,
    (p_dados->>'categoriaId')::uuid,p_dados->>'descricao',(p_dados->>'competencia')::date,(p_dados->>'vencimento')::date,(p_dados->>'centavos')::bigint);
 when 'pagar' then
  u:=financeiro_interno.exigir_permissao(s,'pagar.registrar');
  v_id:=financeiro_interno.pagar_despesa_f05(s,(p_dados->>'chave')::uuid,(p_dados->>'despesaId')::uuid,(p_dados->>'contaId')::uuid,
   p_dados->>'forma',(p_dados->>'data')::date,(p_dados->>'centavos')::bigint);
 else
  raise exception using errcode='22023',message='FINANCEIRO_ACAO_NAO_SUPORTADA';
 end case;
 return jsonb_build_object('id',v_id,'status','registrado');
end
$$;
create function public.financeiro_despesas_f08b(p_acao text,p_dados jsonb)
returns jsonb language sql security invoker set search_path='' as $$
 select financeiro_interno.despesas_operacoes_f08b(p_acao,p_dados)
$$;
revoke all on function financeiro_interno.despesas_operacoes_f08b(text,jsonb),public.financeiro_despesas_f08b(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.despesas_operacoes_f08b(text,jsonb),public.financeiro_despesas_f08b(text,jsonb) to authenticated;
