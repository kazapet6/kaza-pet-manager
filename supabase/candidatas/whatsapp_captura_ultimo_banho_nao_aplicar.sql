-- CANDIDATA: NÃO APLICAR EM PRODUÇÃO SEM HOMOLOGAÇÃO.
-- Evento já cadastrado: ULTIMO_BANHO_PACOTE (último crédito efetivamente consumido).
-- Nenhum backfill, envio direto ou alteração do fluxo de créditos.
create or replace function mensageria_interna.whatsapp_capturar_ultimo_banho()
returns trigger language plpgsql security definer
set search_path = '' set lock_timeout = '1s'
as $function$
declare escopo record; contexto jsonb;
begin
  if new.estado_novo is distinct from 'consumido'
    or new.estado_anterior is not distinct from new.estado_novo
    or new.atendimento_id is null then return null; end if;

  for escopo in
    select distinct u.empresa_id,u.unidade_id,r.servico_banho_id
    from public.contrato_ciclos ci
    join public.contratos k on k.id=ci.contrato_id
    join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
    join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
    join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
    where ci.id=new.ciclo_id and r.evento_codigo='ULTIMO_BANHO_PACOTE'
      and r.servico_banho_id=i.servico_id
      and r.validada_em is not null and r.lote_ativo_desde is not null
      and r.validada_em<=r.lote_ativo_desde and new.ocorrido_em>=r.lote_ativo_desde
  loop
    contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(
      new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
    -- Exige todos os banhos efetivamente consumidos, não apenas ausência de reservas.
    if contexto is null
       or coalesce((contexto->>'TOTAL_BANHOS_PACOTE')::integer,0)<=0
       or (contexto->>'BANHOS_UTILIZADOS')::integer is distinct from
          (contexto->>'TOTAL_BANHOS_PACOTE')::integer
       or (contexto->>'BANHOS_RESTANTES')::integer is distinct from 0
       or nullif(btrim(contexto->>'NOME_TUTOR'),'') is null
       or nullif(btrim(contexto->>'NOME_PET'),'') is null
       or nullif(btrim(contexto->>'NOME_PACOTE'),'') is null
    then continue; end if;

    contexto:=contexto||jsonb_build_object(
      'NOME_TUTOR', (regexp_split_to_array(btrim(contexto->>'NOME_TUTOR'),'[[:space:]]+'))[1],
      'atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id);
    -- A chave por ciclo impede duplicidade mesmo após reprocessamento do consumo.
    -- O registrador existente valida escopo, piloto/comercial, data de corte e idempotência.
    perform mensageria_interna.whatsapp_registrar_evento(
      escopo.empresa_id,escopo.unidade_id,'ULTIMO_BANHO_PACOTE',
      new.ciclo_id::text,new.ocorrido_em,contexto);
  end loop;
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de ultimo banho. SQLSTATE %',sqlstate;
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_ultimo_banho()
from public,anon,authenticated;
drop trigger if exists whatsapp_captura_ultimo_banho on public.contrato_credito_eventos;
create constraint trigger whatsapp_captura_ultimo_banho
after insert on public.contrato_credito_eventos
deferrable initially deferred for each row
when (new.estado_novo='consumido' and new.atendimento_id is not null)
execute function mensageria_interna.whatsapp_capturar_ultimo_banho();

-- Requisitos anteriores à ativação:
-- regra exclusiva com serviço de banho, modelo publicado e aprovado pela Meta;
-- allowlists de administração, submissão, ativação e reserva do worker;
-- validar destinatário/consentimento e parâmetros no fluxo existente.
-- Não substituir RESUMO_USO_PACOTE nem ativar cobrança ou venda inteligente.
