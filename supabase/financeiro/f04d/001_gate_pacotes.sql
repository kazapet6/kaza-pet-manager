-- F04D: gate obrigatório no banco. Apenas candidato; não ativar o corte
-- antes de integrar a geração de obrigações e todas as rotas comerciais.
-- Triggers não são RPCs: derivam o tutor da própria linha comercial, inclusive
-- nas operações executadas pelo worker autorizado com service_role.
create function financeiro_interno.bloquear_pacote_devedor_f04d()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; c text; total numeric;
begin
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then return new; end if;
 if tg_relid='public.contratos'::regclass then
  c:=new.cliente_id;
 elsif tg_relid='public.contrato_ciclos'::regclass then
  select cliente_id into strict c from public.contratos where id=new.contrato_id;
 else raise exception using errcode='55000',message='FINANCEIRO_GATE_FONTE_INVALIDA'; end if;
 -- Os triggers comerciais 043 são executados primeiro; após seus locks,
 -- serializar no mesmo escopo utilizado pelas baixas e ajustes financeiros.
 perform id from financeiro_interno.escopos where id=s for update;
 select coalesce(sum(saldo_centavos),0) into total from financeiro_interno.saldos_receber where escopo_id=s and cliente_id=c;
 if total>0 then raise exception using errcode='P0001',message='FINANCEIRO_TUTOR_DEVE',
  detail='Quitação das dívidas anteriores obrigatória para venda ou renovação de pacote.'; end if;
 return new;
end
$$;
create trigger zz_financeiro_f04d_gate_venda before insert on public.contratos
 for each row execute function financeiro_interno.bloquear_pacote_devedor_f04d();
create trigger zz_financeiro_f04d_gate_ciclo before insert on public.contrato_ciclos
 for each row execute function financeiro_interno.bloquear_pacote_devedor_f04d();

-- Consulta sem mutação para avisos na Agenda. Não constitui autorização para
-- vender/renovar: o trigger revalida o saldo sob lock no instante da gravação.
create function financeiro_interno.situacao_cliente_f04d(p_cliente text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s uuid; total numeric; atraso numeric; credito numeric;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='FINANCEIRO_SEM_PERMISSAO'; end if;
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 perform financeiro_interno.exigir_permissao(s,'receber.consultar');
 if not exists(select 1 from public.clientes where id=p_cliente) then raise exception using errcode='22023',message='FINANCEIRO_CLIENTE_INVALIDO'; end if;
 select coalesce(sum(saldo_centavos),0),coalesce(sum(saldo_centavos) filter(where situacao='atrasada'),0)
 into total,atraso from financeiro_interno.saldos_receber where escopo_id=s and cliente_id=p_cliente;
 select coalesce((select saldo_centavos from financeiro_interno.creditos_clientes where escopo_id=s and cliente_id=p_cliente),0) into credito;
 return jsonb_build_object('saldoDevedor',total::text,'saldoAtrasado',atraso::text,'creditoLivre',credito::text,
 'avulsoPermitido',true,'aviso',total>0,'pacotePermitido',total=0,'renovacaoPermitida',total=0);
end
$$;
create function public.financeiro_situacao_cliente_f04d(p_cliente text)
returns jsonb language sql stable security invoker set search_path='' as $$
 select financeiro_interno.situacao_cliente_f04d(p_cliente)
$$;
revoke all on function financeiro_interno.bloquear_pacote_devedor_f04d(),financeiro_interno.situacao_cliente_f04d(text),public.financeiro_situacao_cliente_f04d(text) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.situacao_cliente_f04d(text),public.financeiro_situacao_cliente_f04d(text) to authenticated;

-- Lista privada para futura retomada automática. Não materializa ciclo nem
-- substitui revalidação da capacidade e idempotência pelo motor comercial.
-- Apenas ciclos concluídos após a abertura, sem reativar histórico.
create view financeiro_interno.renovacoes_pendentes_f04d with(security_invoker=true) as
select f.escopo_id,ct.cliente_id,ct.id contrato_id,ci.id ciclo_anterior_id,ci.concluido_em,
 coalesce(s.saldo,0) saldo_devedor_centavos,
 case when coalesce(s.saldo,0)>0 then 'suspensa_por_divida' else 'elegivel_revalidacao_comercial' end situacao
from financeiro_interno.corte_comercial f
join public.contratos ct on ct.status='ativo' and ct.renovacao_automatica
join lateral (select x.* from public.contrato_ciclos x where x.contrato_id=ct.id order by x.numero desc limit 1) ci on true
left join lateral (select sum(x.saldo_centavos) saldo from financeiro_interno.saldos_receber x
 where x.escopo_id=f.escopo_id and x.cliente_id=ct.cliente_id) s on true
where ci.estado='concluido' and not ci.encerramento_pendente and ci.concluido_em>=f.ativado_em
 and public.ciclo_comercial_concluido_043(ci.id)
 and not exists(select 1 from public.contrato_ciclos h where h.contrato_id=ct.id and h.numero<ci.numero
  and (h.estado<>'concluido' or h.encerramento_pendente or not public.ciclo_comercial_concluido_043(h.id)));
revoke all on financeiro_interno.renovacoes_pendentes_f04d from public,anon,authenticated,service_role;
