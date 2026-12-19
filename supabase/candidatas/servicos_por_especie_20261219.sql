-- Serviços por espécie (cão/gato): trava no banco para itens NOVOS. Só HML até autorização.
-- Regra: serviço atende a espécie só se houver linha ATIVA em servico_especies. Sem linha ou linha inativa = não atende.
-- Nunca revalida o que já existe: os gatilhos só disparam em INSERT e na troca de servico_id (e na troca de espécie do pacote).
-- Pet/atendimento/contrato sem espécie conhecida e pacote sem especie_elegivel (cadastro antigo) não são validados.
-- Desfazer: servicos_por_especie_20261219_rollback.sql

create or replace function public.servico_atende_especie(p_servico uuid, p_especie text)
returns boolean language sql stable security definer set search_path to 'pg_catalog' as $$
  select exists(select 1 from public.servico_especies where servico_id = p_servico and especie = p_especie and ativo)
$$;
revoke all on function public.servico_atende_especie(uuid, text) from public, anon, authenticated;

create or replace function public.validar_servico_especie_item()
returns trigger language plpgsql security definer set search_path to 'pg_catalog' as $$
declare v_especie text; v_nome text; v_ativo boolean := true;
begin
  if tg_op = 'UPDATE' and new.servico_id is not distinct from old.servico_id then return new; end if;
  if tg_table_name = 'atendimento_servicos' then
    select coalesce(a.pet_especie_snapshot, p.especie) into v_especie
      from public.atendimentos a left join public.pets p on p.id = a.pet_id where a.id = new.atendimento_id;
    v_ativo := coalesce(new.ativo, true);
  elsif tg_table_name = 'contrato_itens' then
    select coalesce(c.pet_especie_snapshot, p.especie) into v_especie
      from public.contratos c left join public.pets p on p.id = c.pet_id where c.id = new.contrato_id;
  elsif tg_table_name = 'pacote_servicos' then
    select especie_elegivel into v_especie from public.pacotes where id = new.pacote_id;
    v_ativo := coalesce(new.ativo, true);
  end if;
  if v_especie is null or not v_ativo then return new; end if;
  if not public.servico_atende_especie(new.servico_id, v_especie) then
    select nome into v_nome from public.servicos where id = new.servico_id;
    raise exception 'O serviço % não atende %. Nada foi alterado.', coalesce(v_nome, 'escolhido'),
      case v_especie when 'gato' then 'gato' when 'cao' then 'cão' else v_especie end using errcode = 'P0461';
  end if;
  return new;
end $$;
revoke all on function public.validar_servico_especie_item() from public, anon, authenticated;

create or replace function public.validar_pacote_especie_troca()
returns trigger language plpgsql security definer set search_path to 'pg_catalog' as $$
declare v_item record;
begin
  if new.especie_elegivel is null or new.especie_elegivel is not distinct from old.especie_elegivel then return new; end if;
  for v_item in select s.nome, ps.servico_id from public.pacote_servicos ps join public.servicos s on s.id = ps.servico_id
                where ps.pacote_id = new.id and ps.ativo loop
    if not public.servico_atende_especie(v_item.servico_id, new.especie_elegivel) then
      raise exception 'O serviço % não atende %. Nada foi alterado.', v_item.nome,
        case new.especie_elegivel when 'gato' then 'gato' else 'cão' end using errcode = 'P0461';
    end if;
  end loop;
  return new;
end $$;
revoke all on function public.validar_pacote_especie_troca() from public, anon, authenticated;

drop trigger if exists a000_validar_servico_especie on public.atendimento_servicos;
create trigger a000_validar_servico_especie before insert or update of servico_id on public.atendimento_servicos
  for each row execute function public.validar_servico_especie_item();
drop trigger if exists a000_validar_servico_especie on public.contrato_itens;
create trigger a000_validar_servico_especie before insert or update of servico_id on public.contrato_itens
  for each row execute function public.validar_servico_especie_item();
drop trigger if exists a000_validar_servico_especie on public.pacote_servicos;
create trigger a000_validar_servico_especie before insert or update of servico_id on public.pacote_servicos
  for each row execute function public.validar_servico_especie_item();
drop trigger if exists a000_validar_pacote_especie_troca on public.pacotes;
create trigger a000_validar_pacote_especie_troca before update of especie_elegivel on public.pacotes
  for each row execute function public.validar_pacote_especie_troca();

-- Salvar pacote: espécie obrigatória (criar sempre; editar quando o pacote ficar ativo e ainda não tiver espécie).
create or replace function public.salvar_pacote_completo(p_intencao jsonb)
 returns jsonb language plpgsql security definer set search_path to 'pg_catalog' as $function$
declare v_operacao text;v_chave uuid;v_hash text;v_nome text;v_ativo boolean;v_pacote_id uuid;
 v_versao_esperada bigint;v_versao_atual bigint;v_servicos jsonb;v_item jsonb;v_item_id uuid;
 v_resposta jsonb;v_existente public.pacote_operacoes_idempotentes%rowtype;v_desconto numeric;
 v_especie_in text;v_especie_atual text;v_especie text;v_nome_servico text;
begin
 if p_intencao is null or jsonb_typeof(p_intencao)<>'object' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Intenção inválida.');end if;
 v_operacao=p_intencao->>'operacao';v_chave=(p_intencao->>'chaveIdempotencia')::uuid;v_hash=md5((p_intencao-'chaveIdempotencia')::text);
 v_nome=btrim(p_intencao->>'nome');v_ativo=(p_intencao->>'ativo')::boolean;v_servicos=p_intencao->'servicos';
 if v_operacao not in('criar','editar') or v_chave is null or char_length(v_nome) not between 1 and 120 or jsonb_typeof(v_servicos)<>'array' then return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Dados do Pacote inválidos.');end if;
 if v_ativo and jsonb_array_length(v_servicos)=0 then return jsonb_build_object('status','invalido','codigo','COMPOSICAO_OBRIGATORIA','mensagem','Pacote ativo precisa possuir Serviços.');end if;
 v_especie_in=nullif(btrim(coalesce(p_intencao->>'especieElegivel','')),'');
 if v_especie_in is not null and v_especie_in not in('cao','gato') then return jsonb_build_object('status','invalido','codigo','ESPECIE_INVALIDA','mensagem','Espécie do pacote inválida. Escolha cão ou gato.');end if;
 perform pg_advisory_xact_lock(hashtextextended('pacote:'||v_chave::text,0));
 select * into v_existente from public.pacote_operacoes_idempotentes where chave_idempotencia=v_chave;
 if found then if v_existente.hash_requisicao<>v_hash then return jsonb_build_object('status','invalido','codigo','IDEMPOTENCIA_CONFLITANTE','mensagem','A chave de tentativa pertence a outra operação.');end if;return v_existente.resposta;end if;
 if exists(select 1 from jsonb_array_elements(v_servicos) e group by e->>'servicoId' having count(*)>1) then return jsonb_build_object('status','invalido','codigo','SERVICO_DUPLICADO','mensagem','Um Serviço aparece mais de uma vez no Pacote.');end if;
 if v_operacao='editar' then
  v_pacote_id=(p_intencao->>'pacoteId')::uuid;v_versao_esperada=(p_intencao->>'versaoEsperada')::bigint;
  select versao,especie_elegivel into v_versao_atual,v_especie_atual from public.pacotes where id=v_pacote_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','PACOTE_NAO_ENCONTRADO','mensagem','Pacote não encontrado.');end if;
  if v_versao_atual<>v_versao_esperada then return jsonb_build_object('status','conflito','codigo','VERSAO_DIVERGENTE','mensagem','O Pacote foi alterado por outra sessão. Recarregue e tente novamente.');end if;
  v_especie=coalesce(v_especie_in,v_especie_atual);
  if v_especie is null and v_ativo then return jsonb_build_object('status','invalido','codigo','ESPECIE_OBRIGATORIA','mensagem','Escolha a espécie do pacote (cão ou gato) para salvar.');end if;
 else
  v_especie=v_especie_in;
  if v_especie is null then return jsonb_build_object('status','invalido','codigo','ESPECIE_OBRIGATORIA','mensagem','Escolha a espécie do pacote (cão ou gato) para salvar.');end if;
 end if;
 if v_especie is not null then
  for v_item in select value from jsonb_array_elements(v_servicos) loop
   if not public.servico_atende_especie((v_item->>'servicoId')::uuid,v_especie) then
    select nome into v_nome_servico from public.servicos where id=(v_item->>'servicoId')::uuid;
    return jsonb_build_object('status','invalido','codigo','SERVICO_ESPECIE_INCOMPATIVEL','mensagem','O serviço '||coalesce(v_nome_servico,'escolhido')||' não atende '||case v_especie when 'gato' then 'gato' else 'cão' end||'. Nada foi alterado.');
   end if;
  end loop;
 end if;
 if v_operacao='criar' then v_pacote_id=gen_random_uuid();insert into public.pacotes(id,nome,tipo,transporte_incluido,ativo,versao,especie_elegivel)values(v_pacote_id,v_nome,null,true,false,0,v_especie);v_versao_atual=0;
 else delete from public.pacote_servicos where pacote_id=v_pacote_id;update public.pacotes set especie_elegivel=v_especie where id=v_pacote_id and especie_elegivel is distinct from v_especie;end if;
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
