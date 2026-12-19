-- Desfaz servicos_por_especie_20261219.sql: remove as travas e devolve salvar_pacote_completo ao texto anterior.
-- Não apaga dados. A coluna pacotes.especie_elegivel e servico_especies continuam como estão.
drop trigger if exists a000_validar_servico_especie on public.atendimento_servicos;
drop trigger if exists a000_validar_servico_especie on public.contrato_itens;
drop trigger if exists a000_validar_servico_especie on public.pacote_servicos;
drop trigger if exists a000_validar_pacote_especie_troca on public.pacotes;
drop function if exists public.validar_servico_especie_item();
drop function if exists public.validar_pacote_especie_troca();
drop function if exists public.servico_atende_especie(uuid, text);

CREATE OR REPLACE FUNCTION public.salvar_pacote_completo(p_intencao jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare v_operacao text;v_chave uuid;v_hash text;v_nome text;v_ativo boolean;v_pacote_id uuid;
 v_versao_esperada bigint;v_versao_atual bigint;v_servicos jsonb;v_item jsonb;v_item_id uuid;
 v_resposta jsonb;v_existente public.pacote_operacoes_idempotentes%rowtype;v_desconto numeric;
begin
 if p_intencao is null or jsonb_typeof(p_intencao)<>'object' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Intenção inválida.');end if;
 v_operacao=p_intencao->>'operacao';v_chave=(p_intencao->>'chaveIdempotencia')::uuid;v_hash=md5((p_intencao-'chaveIdempotencia')::text);
 v_nome=btrim(p_intencao->>'nome');v_ativo=(p_intencao->>'ativo')::boolean;v_servicos=p_intencao->'servicos';
 if v_operacao not in('criar','editar') or v_chave is null or char_length(v_nome) not between 1 and 120 or jsonb_typeof(v_servicos)<>'array' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Dados do Pacote inválidos.');end if;
 if v_ativo and jsonb_array_length(v_servicos)=0 then return jsonb_build_object('status','invalido','codigo','COMPOSICAO_OBRIGATORIA','mensagem','Pacote ativo precisa possuir Serviços.');end if;
 perform pg_advisory_xact_lock(hashtextextended('pacote:'||v_chave::text,0));
 select * into v_existente from public.pacote_operacoes_idempotentes where chave_idempotencia=v_chave;
 if found then if v_existente.hash_requisicao<>v_hash then return jsonb_build_object('status','invalido','codigo','IDEMPOTENCIA_CONFLITANTE','mensagem','A chave de tentativa pertence a outra operação.');end if;return v_existente.resposta;end if;
 if exists(select 1 from jsonb_array_elements(v_servicos) e group by e->>'servicoId' having count(*)>1) then return jsonb_build_object('status','invalido','codigo','SERVICO_DUPLICADO','mensagem','Um Serviço aparece mais de uma vez no Pacote.');end if;
 if v_operacao='criar' then v_pacote_id=gen_random_uuid();insert into public.pacotes(id,nome,tipo,transporte_incluido,ativo,versao)values(v_pacote_id,v_nome,null,true,false,0);v_versao_atual=0;
 else v_pacote_id=(p_intencao->>'pacoteId')::uuid;v_versao_esperada=(p_intencao->>'versaoEsperada')::bigint;select versao into v_versao_atual from public.pacotes where id=v_pacote_id for update;if not found then return jsonb_build_object('status','invalido','codigo','PACOTE_NAO_ENCONTRADO','mensagem','Pacote não encontrado.');end if;if v_versao_atual<>v_versao_esperada then return jsonb_build_object('status','conflito','codigo','VERSAO_DIVERGENTE','mensagem','O Pacote foi alterado por outra sessão. Recarregue e tente novamente.');end if;delete from public.pacote_servicos where pacote_id=v_pacote_id;end if;
 for v_item in select value from jsonb_array_elements(v_servicos) loop
  v_desconto=(v_item->>'descontoPercentual')::numeric;
  if v_desconto is null or v_desconto<0 or v_desconto>100 then raise exception 'DESCONTO_INVALIDO';end if;
  if not exists(select 1 from public.servicos where id=(v_item->>'servicoId')::uuid and ativo) then raise exception 'SERVICO_INDISPONIVEL';end if;
  if not exists(select 1 from public.unidades_periodo where codigo=v_item->>'intervaloUnidade' and ativo) or not exists(select 1 from public.unidades_periodo where codigo=v_item->>'offsetInicialUnidade' and ativo) then raise exception 'UNIDADE_INVALIDA';end if;
  v_item_id=gen_random_uuid();
  insert into public.pacote_servicos(id,pacote_id,servico_id,ordem_exibicao,quantidade_por_ciclo,intervalo_quantidade,intervalo_unidade,offset_inicial_quantidade,offset_inicial_unidade,preco_pacote_base_unitario,desconto_percentual,ativo)
  values(v_item_id,v_pacote_id,(v_item->>'servicoId')::uuid,(v_item->>'ordem')::integer,(v_item->>'quantidadePorCiclo')::integer,(v_item->>'intervaloQuantidade')::integer,v_item->>'intervaloUnidade',(v_item->>'offsetInicialQuantidade')::integer,v_item->>'offsetInicialUnidade',0,v_desconto,true);
 end loop;
 update public.pacotes set nome=v_nome,ativo=v_ativo,versao=v_versao_atual+1 where id=v_pacote_id;
 v_resposta=jsonb_build_object('status','salvo','pacoteId',v_pacote_id,'versao',v_versao_atual+1);
 insert into public.pacote_operacoes_idempotentes(chave_idempotencia,hash_requisicao,resposta)values(v_chave,v_hash,v_resposta);return v_resposta;
exception when unique_violation then return jsonb_build_object('status','invalido','codigo','DUPLICIDADE','mensagem','Nome, Serviço ou ordem duplicada.');
 when check_violation or foreign_key_violation or invalid_text_representation or numeric_value_out_of_range then return jsonb_build_object('status','invalido','codigo','DADOS_INVALIDOS','mensagem','A composição possui dados inválidos.');
 when others then if sqlerrm in('SERVICO_INDISPONIVEL','UNIDADE_INVALIDA','DESCONTO_INVALIDO') then return jsonb_build_object('status','invalido','codigo',sqlerrm,'mensagem','A composição referencia configuração indisponível ou inválida.');end if;raise;
end;$function$;
