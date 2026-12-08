begin;
set local lock_timeout='3s';

-- Política operacional declarada pelo proprietário em 03/12/2026.
-- Somente inclusão interna autenticada; não reativa revogações,
-- não autoriza números inválidos/compartilhados, nem inclui marketing.
create function mensageria_interna.consentir_whatsapp_no_cadastro()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='3s'
as $$
declare
  v_operador uuid:=auth.uid();
  v_tel text;
  v_unidade record;
  v_dest uuid;
  v_agora timestamptz:=clock_timestamp();
begin
  if v_operador is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'internal'
    or current_setting('kaza.consentimento_explicito',true)='1' then
    return new;
  end if;
  if (select count(*) from mensageria_interna.unidades)<>1 then return new; end if;
  select u.empresa_id,u.unidade_id into v_unidade
    from mensageria_interna.clientes_unidades u where u.cliente_id=new.id;
  if not found then return new; end if;
  v_tel:=mensageria_interna.whatsapp_normalizar_br(new.whatsapp);
  if v_tel is null
    or exists(select 1 from public.clientes c where c.id<>new.id and mensageria_interna.whatsapp_normalizar_br(c.whatsapp)=v_tel)
    or exists(select 1 from public.mensageria_destinatarios d where d.cliente_id=new.id or d.telefone=v_tel)
    or exists(select 1 from mensageria_interna.whatsapp_consentimentos a where a.cliente_id=new.id)
  then return new; end if;
  insert into public.mensageria_destinatarios(cliente_id,telefone,ativo,consentimento)
    values(new.id,v_tel,true,true)
    on conflict(cliente_id) do nothing returning id into v_dest;
  if v_dest is null then return new; end if;
  insert into mensageria_interna.whatsapp_consentimentos
    (empresa_id,unidade_id,cliente_id,destinatario_id,telefone_hash,permitido,origem,referencia,obtido_em,operador_id)
  values(v_unidade.empresa_id,v_unidade.unidade_id,new.id,v_dest,
    encode(sha256(convert_to(v_tel,'UTF8')),'hex'),true,'declaracao_titular',
    'Política de cadastro: autorização operacional ao fornecer WhatsApp; declaração do proprietário em conversa ChatGPT de 03/12/2026.',
    v_agora,v_operador);
  return new;
end;
$$;
revoke all on function mensageria_interna.consentir_whatsapp_no_cadastro() from public,anon,authenticated,service_role;
create trigger clientes_zz_consentimento_cadastro after insert on public.clientes
for each row execute function mensageria_interna.consentir_whatsapp_no_cadastro();

-- O fluxo explícito existente continua transacional, sem dupla autorização.
CREATE OR REPLACE FUNCTION public.salvar_cliente_com_consentimento_whatsapp(p_cliente jsonb, p_id text, p_empresa uuid, p_unidade uuid, p_origem text, p_referencia text, p_obtido_em timestamp with time zone)
 RETURNS clientes
 LANGUAGE plpgsql
 SET search_path TO ''
 SET lock_timeout TO '3s'
AS $function$
declare
  v_cliente public.clientes%rowtype;
  v_resultado jsonb;
  v_flag_anterior text:=current_setting('kaza.consentimento_explicito',true);
begin
  if auth.uid() is null or not coalesce(public.mensageria_editor_unidades_producao() @>
    jsonb_build_array(jsonb_build_object('empresa_id',p_empresa,'unidade_id',p_unidade)),false) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_origem is null or p_origem not in ('whatsapp','presencial','contrato','formulario')
    or p_referencia is null or length(btrim(p_referencia)) not between 5 and 250
    or p_obtido_em is null or p_obtido_em > clock_timestamp() then
    raise exception using errcode='22023',message='EVIDENCIA_OBRIGATORIA';
  end if;
  if coalesce(btrim(p_cliente->>'nome'),'')='' or coalesce(btrim(p_cliente->>'whatsapp'),'')='' then
    raise exception using errcode='22023',message='CADASTRO_INCOMPLETO';
  end if;
  -- Mesma ordem de locks do registro de consentimentos existente.
  perform pg_advisory_xact_lock(hashtextextended('whatsapp:consentimento:'||p_empresa::text,0));
  if p_id is null then
    perform set_config('kaza.consentimento_explicito','1',true);
    insert into public.clientes(nome,whatsapp,endereco,bairro,cidade,observacoes,autorizar_whatsapp_compartilhado)
    values(btrim(p_cliente->>'nome'),btrim(p_cliente->>'whatsapp'),coalesce(p_cliente->>'endereco',''),
      coalesce(p_cliente->>'bairro',''),coalesce(p_cliente->>'cidade',''),coalesce(p_cliente->>'observacoes',''),
      coalesce((p_cliente->>'autorizar_whatsapp_compartilhado')::boolean,false))
    returning * into strict v_cliente;
    perform set_config('kaza.consentimento_explicito',coalesce(v_flag_anterior,''),true);
  else
    update public.clientes set nome=btrim(p_cliente->>'nome'),whatsapp=btrim(p_cliente->>'whatsapp'),
      endereco=coalesce(p_cliente->>'endereco',''),bairro=coalesce(p_cliente->>'bairro',''),
      cidade=coalesce(p_cliente->>'cidade',''),observacoes=coalesce(p_cliente->>'observacoes',''),
      autorizar_whatsapp_compartilhado=coalesce((p_cliente->>'autorizar_whatsapp_compartilhado')::boolean,false)
    where id=p_id returning * into strict v_cliente;
  end if;
  -- Reutiliza a validação de unidade, telefone coincidente e trilha auditável.
  v_resultado:=public.mensageria_admin_automacoes(p_empresa,p_unidade,'consentimento',
    jsonb_build_object('cliente',v_cliente.id,'permitido',true,'origem',p_origem,
      'referencia',btrim(p_referencia),'obtido_em',p_obtido_em));
  if not coalesce((v_resultado->>'ok')::boolean,false) or not coalesce((v_resultado->>'autorizado')::boolean,false) then
    raise exception using errcode='22023',message='CONSENTIMENTO_NAO_REGISTRADO';
  end if;
  return v_cliente;
end;
$function$;
commit;
