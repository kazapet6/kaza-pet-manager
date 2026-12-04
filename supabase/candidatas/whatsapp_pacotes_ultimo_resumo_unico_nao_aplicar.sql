-- CANDIDATA: HML antes de produção. Evita resumo duplicado no último banho.
-- A mensagem final substitui o resumo somente quando a regra final está válida
-- e o evento final foi realmente registrado. Caso contrário, o resumo continua.
create function mensageria_interna.whatsapp_registrar_ultimo_banho_validado(
 p_empresa uuid,p_unidade uuid,p_ciclo uuid,p_servico uuid,p_atendimento uuid,p_ocorrido timestamptz
) returns boolean language plpgsql set search_path='' as $function$
declare contexto jsonb; registrado uuid;
begin
 if not exists(select 1 from mensageria_interna.whatsapp_regras_evento r
   where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE')
   and r.servico_banho_id=p_servico and r.validada_em is not null
   and r.lote_ativo_desde is not null and r.validada_em<=r.lote_ativo_desde
   and p_ocorrido>=r.lote_ativo_desde) then return false; end if;
 contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo,p_servico,p_atendimento);
 if contexto is null or coalesce((contexto->>'TOTAL_BANHOS_PACOTE')::integer,0)<=0
   or (contexto->>'BANHOS_UTILIZADOS')::integer is distinct from (contexto->>'TOTAL_BANHOS_PACOTE')::integer
   or (contexto->>'BANHOS_RESTANTES')::integer is distinct from 0
   or nullif(btrim(contexto->>'NOME_TUTOR'),'') is null
   or nullif(btrim(contexto->>'NOME_PET'),'') is null
   or nullif(btrim(contexto->>'NOME_PACOTE'),'') is null then return false; end if;
 contexto:=contexto||jsonb_build_object('NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
   'atendimento_id',p_atendimento,'ciclo_id',p_ciclo);
 registrado:=mensageria_interna.whatsapp_registrar_evento(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE',p_ciclo::text,p_ocorrido,contexto);
 return registrado is not null or exists(
   select 1 from mensageria_interna.whatsapp_outbox_eventos e
   where (e.empresa_id,e.unidade_id,e.evento_codigo,e.ocorrencia)=(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE',p_ciclo::text)
   and e.invalidado_em is null);
end;
$function$;
revoke all on function mensageria_interna.whatsapp_registrar_ultimo_banho_validado(uuid,uuid,uuid,uuid,uuid,timestamptz) from public,anon,authenticated,service_role;

create or replace function mensageria_interna.whatsapp_capturar_ultimo_banho()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s'
as $function$
declare escopo record;
begin
 if new.estado_novo is distinct from 'consumido' or new.estado_anterior is not distinct from new.estado_novo
  or new.atendimento_id is null then return null; end if;
 for escopo in
   select distinct u.empresa_id,u.unidade_id,i.servico_id
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join mensageria_interna.whatsapp_regras_evento r using(empresa_id,unidade_id)
   where ci.id=new.ciclo_id and r.evento_codigo='ULTIMO_BANHO_PACOTE' and r.servico_banho_id=i.servico_id
 loop
   perform mensageria_interna.whatsapp_registrar_ultimo_banho_validado(escopo.empresa_id,escopo.unidade_id,
     new.ciclo_id,escopo.servico_id,new.atendimento_id,new.ocorrido_em);
 end loop;
 return null;
exception when others then raise log 'Mensageria falhou na captura de ultimo banho. SQLSTATE %',sqlstate; return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_ultimo_banho() from public,anon,authenticated,service_role;

create or replace function mensageria_interna.whatsapp_capturar_uso_credito()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='1s'
as $function$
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
   -- O modelo de resumo vigente exige DATA_PROXIMO_BANHO. Não inventar data.
   contexto:=contexto||jsonb_build_object(
      'NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
      'DATA_PROXIMO_BANHO',coalesce(nullif(contexto->>'DATA_PROXIMO_BANHO',''),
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
revoke all on function mensageria_interna.whatsapp_capturar_uso_credito() from public,anon,authenticated,service_role;
