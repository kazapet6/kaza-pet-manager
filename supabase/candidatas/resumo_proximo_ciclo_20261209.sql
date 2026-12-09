-- RASCUNHO. NÃO APLICAR sem o "sim" do dono. Não foi aplicado em nenhum banco.
-- Resumo de uso do pacote: quando não há próximo atendimento agendado no ciclo, a data do próximo
-- banho passa a ser a data PREVISTA DE INÍCIO DO PRÓXIMO CICLO (em vez de "A definir").
-- Não muda o modelo da Meta nem o texto. Só muda o dado que preenche DATA_PROXIMO_BANHO.
-- Regra de data = a mesma que a renovação automática usa (supabase/functions/renovar-contrato/servico.ts,
-- função proximaAncora). Rollback: resumo_proximo_ciclo_20261209_rollback.sql
begin;

-- Trava: só segue se a função atual for a esperada (ainda com "A definir" e sem a mudança).
do $guard$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='mensageria_interna' and p.proname='whatsapp_capturar_uso_credito';
  if d is null or position('''A definir''' in d)=0 or position('whatsapp_data_proximo_ciclo' in d)>0
     or position('whatsapp_registrar_ultimo_banho_validado' in d)=0 then
    raise exception 'GUARDA: whatsapp_capturar_uso_credito nao esta no estado esperado';
  end if;
end $guard$;

-- Data prevista de início do próximo ciclo, ou NULL quando não dá para calcular com segurança.
create or replace function mensageria_interna.whatsapp_data_proximo_ciclo(p_ciclo uuid)
 returns date
 language plpgsql
 stable
 set search_path to ''
as $function$
declare
  k public.contratos%rowtype;
  ci public.contrato_ciclos%rowtype;
  seguinte public.contrato_ciclos%rowtype;
  datas date[];
  fim date; ultima date; hoje date;
  cadencia integer; intervalo integer; passos integer; i integer; uniforme boolean;
begin
  select * into ci from public.contrato_ciclos where id=p_ciclo;
  if not found then return null; end if;
  select * into k from public.contratos where id=ci.contrato_id;
  -- Sem renovação automática, contrato que não está ativo ou ciclo não pago: não promete ciclo novo.
  if not found or k.status<>'ativo' or not coalesce(k.renovacao_automatica,false) then return null; end if;
  if coalesce(k.valor_contratado,0)>0 and ci.situacao_financeira is distinct from 'pago' then return null; end if;
  -- Regra A do dono: só mostra o próximo ciclo quando o ciclo atual foi TODO usado
  -- (nenhum crédito pendente; perdido não conta como pendente). Sobrou crédito: texto de antes.
  if exists(select 1 from public.contrato_creditos_contexto_044 c
            where c.ciclo_id=p_ciclo and c.estado_comercial not in ('consumido','perdido')) then return null; end if;
  if not exists(select 1 from public.contrato_creditos_contexto_044 c where c.ciclo_id=p_ciclo) then return null; end if;

  -- Se o próximo ciclo já existe, vale a data dele (só quando está de pé).
  select * into seguinte from public.contrato_ciclos where contrato_id=k.id and numero=ci.numero+1;
  if found then
    if seguinte.estado in ('reservado','em_andamento','concluido') then return seguinte.data_ancora_pretendida; end if;
    return null;
  end if;
  if exists(select 1 from public.contrato_ciclos where contrato_id=k.id and numero>ci.numero) then return null; end if;

  select array_agg(d order by d) into datas from (
    select distinct data_operacional d from public.contrato_ciclo_ocorrencias where ciclo_id=p_ciclo) x;
  if datas is null or cardinality(datas)=0 then return null; end if;
  select max(data_atual) into ultima from public.contrato_creditos_contexto_044 where ciclo_id=p_ciclo and data_atual is not null;
  if ultima is null then return null; end if;
  fim:=datas[cardinality(datas)];
  hoje:=(statement_timestamp() at time zone k.timezone_snapshot)::date;

  -- Cadência do banho (7 ou 14 dias), igual à renovação automática.
  select min(case when intervalo_unidade='semana' then intervalo_quantidade*7
                  when intervalo_unidade='dia' then intervalo_quantidade end) into cadencia
    from public.contrato_itens
   where contrato_id=k.id and lower(btrim(servico_nome_snapshot))='banho'
     and case when intervalo_unidade='semana' then intervalo_quantidade*7
              when intervalo_unidade='dia' then intervalo_quantidade end in (7,14);
  if cadencia is not null then
    intervalo:=cadencia;
  else
    uniforme:=cardinality(datas)>=2;
    if uniforme then
      for i in 2..cardinality(datas) loop
        if (datas[i]-datas[i-1])<=0 or (datas[i]-datas[i-1])<>(datas[2]-datas[1]) then uniforme:=false; end if;
      end loop;
    end if;
    intervalo:=case when uniforme then datas[2]-datas[1] else 7 end;
  end if;
  passos:=greatest(1,ceil((greatest(ultima+1,hoje)-fim)::numeric/intervalo)::integer);
  return fim+passos*intervalo;
exception when others then
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_data_proximo_ciclo(uuid) from public,anon,authenticated,service_role;

-- Mesma função de hoje; muda só a data do próximo banho quando não há atendimento agendado.
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_uso_credito()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record; contexto jsonb;
begin
 if new.estado_novo is distinct from 'consumido' or new.estado_anterior is not distinct from new.estado_novo
   or new.atendimento_id is null then return null; end if;
 for escopo in
   select distinct u.empresa_id,u.unidade_id,r.servico_banho_id
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join mensageria_interna.whatsapp_regras_evento r using(empresa_id,unidade_id)
   where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE' and r.servico_banho_id=i.servico_id
     and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde
 loop
   contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
   if contexto is null then continue; end if;
   if mensageria_interna.whatsapp_registrar_ultimo_banho_validado(escopo.empresa_id,escopo.unidade_id,
     new.ciclo_id,escopo.servico_banho_id,new.atendimento_id,new.ocorrido_em) then continue; end if;
   -- 1) próximo atendimento agendado; 2) início previsto do próximo ciclo; 3) texto de antes.
   contexto:=contexto||jsonb_build_object(
      'NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
      'DATA_PROXIMO_BANHO',coalesce(nullif(contexto->>'DATA_PROXIMO_BANHO',''),
        to_char(mensageria_interna.whatsapp_data_proximo_ciclo(new.ciclo_id),'YYYY-MM-DD'),
        case when (contexto->>'TOTAL_BANHOS_PACOTE')::integer=(contexto->>'BANHOS_UTILIZADOS')::integer
          then 'Não há outro banho neste ciclo' else 'A definir' end),
      'atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id);
   perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,'RESUMO_USO_PACOTE',
     new.ocorrencia_id::text||':'||new.contrato_item_id::text,new.ocorrido_em,contexto);
 end loop;
 return null;
exception when others then raise log 'Mensageria falhou na captura de credito. SQLSTATE %',sqlstate; return null;
end;
$function$;

commit;
