-- Somente catálogo editorial. Nenhuma regra, versão publicada ou fila é ativada.
insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel,descricao) values
 ('CONFIRMACAO_AGENDAMENTO','Solicitação de confirmação','agenda','reservado',false,'Evento separado de NOVO_AGENDAMENTO; migrar o comportamento legado antes de ativar.'),
 ('REMARCACAO_SOLICITADA_WHATSAPP','Solicitação de remarcação','agenda','reservado',false,'Recebimento do pedido sem alteração automática do horário.'),
 ('AGENDAMENTO_REMARCADO','Agendamento remarcado','agenda','reservado',false,'Alteração efetivamente persistida.'),
 ('AGENDAMENTO_CANCELADO','Agendamento cancelado','agenda','reservado',false,'Cancelamento efetivamente persistido.'),
 ('PACOTE_CONTRATADO','Pacote contratado','contrato','reservado',false,'Venda persistida, distinta da ativação e do pagamento.'),
 ('RESUMO_USO_PACOTE','Resumo de utilização do pacote','pacotes','reservado',false,'Consumo efetivo e idempotente de crédito.'),
 ('ULTIMO_BANHO_PACOTE','Último banho do pacote','pacotes','reservado',false,'Último crédito efetivamente consumido no ciclo.'),
 ('RENOVACAO_PROXIMA','Renovação próxima','contrato','reservado',false,'Aviso de fim do ciclo por regra temporal configurável.'),
 ('PACOTE_RENOVADO','Pacote renovado','contrato','reservado',false,'Renovação efetiva com identificação do novo ciclo.'),
 ('RESUMO_USO_PLANO','Histórico de utilização da assinatura','contrato','reservado',false,'Depende da implementação do modelo de assinatura.'),
 ('CONTRATO_GERADO','Contrato gerado','contrato','reservado',false,'Contrato efetivamente gerado e disponível para acesso seguro.'),
 ('PET_RECEBIDO','Pet recebido','atendimento','reservado',false,'Check-in confirmado.'),
 ('ATENDIMENTO_INICIADO','Atendimento iniciado','atendimento','reservado',false,'Mudança efetiva do status.'),
 ('TAXIDOG_A_CAMINHO','TaxiDog a caminho','atendimento','reservado',false,'Início efetivo da coleta; respeitar ciclo e destinatário.'),
 ('PET_ENTREGUE','Pet entregue','atendimento','reservado',false,'Entrega confirmada, não apenas término do serviço.'),
 ('AVALIACAO_ATENDIMENTO','Avaliação do atendimento','atendimento','reservado',false,'Após conclusão; requer avaliação de categoria e template Meta.'),
 ('PAGAMENTO_RECEBIDO','Pagamento recebido','atendimento','reservado',false,'Recebimento financeiro confirmado, não previsão de pagamento.')
on conflict(codigo) do nothing;

create table mensageria_interna.whatsapp_editor_rascunhos (
 id uuid primary key default gen_random_uuid(),
 empresa_id uuid not null,
 unidade_id uuid not null,
 evento_codigo text not null references public.mensageria_eventos_catalogo(codigo),
 nome text not null check(length(btrim(nome)) between 1 and 120),
 versao integer not null check(versao>0),
 texto text not null check(length(texto)<=4096),
 operador_id uuid not null references auth.users(id) on delete restrict,
 criado_em timestamptz not null default clock_timestamp(),
 foreign key(empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id),
 unique(empresa_id,unidade_id,evento_codigo,versao)
);
alter table mensageria_interna.whatsapp_editor_rascunhos enable row level security;
revoke all on mensageria_interna.whatsapp_editor_rascunhos from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_editor_unidades()
returns jsonb language sql stable security definer set search_path='' as $scope$
 select coalesce(jsonb_agg(jsonb_build_object('empresa_id',u.empresa_id,'unidade_id',u.unidade_id,'nome',u.nome) order by u.nome,u.unidade_id),'[]'::jsonb)
 from mensageria_interna.unidades u
 where auth.uid() is not null and mensageria_interna.whatsapp_administrar(u.empresa_id,u.unidade_id)
$scope$;
revoke all on function mensageria_interna.whatsapp_editor_unidades() from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_editor_unidades() to authenticated;
create function public.mensageria_editor_unidades_producao()
returns jsonb language sql stable security invoker set search_path='' as $rpc$
 select mensageria_interna.whatsapp_editor_unidades()
$rpc$;
revoke all on function public.mensageria_editor_unidades_producao() from public,anon,authenticated,service_role;
grant execute on function public.mensageria_editor_unidades_producao() to authenticated;

create function mensageria_interna.whatsapp_editor_producao(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $editor$
declare ev text; nome text; texto text; atual integer; esperado integer; novo mensageria_interna.whatsapp_editor_rascunhos%rowtype;
begin
 if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
   raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
 end if;
 if p_acao='consultar' then
   return jsonb_build_object(
    'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.contexto,e.label),'[]'::jsonb) from public.mensageria_eventos_catalogo e),
    'tags',(select coalesce(jsonb_agg(to_jsonb(v) order by v.label),'[]'::jsonb) from public.mensageria_variaveis_catalogo v),
    'rascunhos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.evento_codigo),'[]'::jsonb) from (
      select distinct on (evento_codigo) id,evento_codigo,nome,texto,versao,criado_em from mensageria_interna.whatsapp_editor_rascunhos
      where (empresa_id,unidade_id)=(p_empresa,p_unidade) order by evento_codigo,versao desc) r),
    'modelos_sistema',(select coalesce(jsonb_agg(to_jsonb(r) order by r.evento_codigo,r.nome),'[]'::jsonb) from (
      select rg.evento_codigo,rg.nome,rg.ativo,mo.nome modelo_nome,mo.contexto,mo.codigo modelo_codigo,
             v.numero,v.estado,v.texto from public.mensageria_regras rg
      join public.mensageria_modelo_versoes v on v.id=rg.modelo_versao_id join public.mensageria_modelos mo on mo.id=v.modelo_id
      where rg.nome='padrao_sistema') r),
    'publicacao_habilitada',false,
    'envio_comercial_ativo',exists(select 1 from mensageria_interna.whatsapp_comercial_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.ativo and c.cliente_teste is null)
   );
 elsif p_acao='salvar_rascunho' then
   if p_dados is null or jsonb_typeof(p_dados)<>'object' or pg_column_size(p_dados)>24000 then
     raise exception using errcode='22023',message='DADOS_INVALIDOS';
   end if;
   ev:=p_dados->>'evento_codigo'; nome:=btrim(p_dados->>'nome'); texto:=p_dados->>'texto';
   if jsonb_typeof(p_dados->'versao_esperada') is distinct from 'number' or coalesce(p_dados->>'versao_esperada','') !~ '^[0-9]{1,9}$' then
     raise exception using errcode='22023',message='VERSAO_OBRIGATORIA';
   end if;
   esperado:=(p_dados->>'versao_esperada')::integer;
   if ev is null or not exists(select 1 from public.mensageria_eventos_catalogo e where e.codigo=ev)
      or nome is null or length(nome) not between 1 and 120 or texto is null or length(texto)>4096 then
     raise exception using errcode='22023',message='MODELO_INVALIDO';
   end if;
   perform pg_advisory_xact_lock(hashtextextended('whatsapp:editor:'||p_empresa||':'||p_unidade||':'||ev,0));
   select coalesce(max(r.versao),0) into atual from mensageria_interna.whatsapp_editor_rascunhos r
     where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,ev);
   if atual<>esperado then raise exception using errcode='40001',message='RECARREGUE_O_RASCUNHO'; end if;
   insert into mensageria_interna.whatsapp_editor_rascunhos(empresa_id,unidade_id,evento_codigo,nome,versao,texto,operador_id)
     values(p_empresa,p_unidade,ev,nome,atual+1,texto,auth.uid()) returning * into novo;
   return jsonb_build_object('id',novo.id,'evento_codigo',ev,'nome',nome,'texto',texto,'versao',novo.versao,'criado_em',novo.criado_em,'estado','rascunho','publicado',false);
 else
   raise exception using errcode='22023',message='ACAO_INVALIDA_OU_PUBLICACAO_BLOQUEADA';
 end if;
end
$editor$;
revoke all on function mensageria_interna.whatsapp_editor_producao(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_editor_producao(uuid,uuid,text,jsonb) to authenticated;

create function public.mensageria_editor_producao(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $rpc$
 select mensageria_interna.whatsapp_editor_producao(p_empresa,p_unidade,p_acao,p_dados)
$rpc$;
revoke all on function public.mensageria_editor_producao(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_editor_producao(uuid,uuid,text,jsonb) to authenticated;
