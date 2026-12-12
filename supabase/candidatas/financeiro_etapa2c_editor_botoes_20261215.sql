-- CANDIDATA (rascunho): Editor da Mensageria aceita modelos COM botões de resposta rápida (eventos de cobrança).
-- NÃO aplicar em produção sem o "sim" do dono. Só HML. Rollback: financeiro_etapa2c_rollback_20261215.sql
-- Os 9 eventos que já existiam seguem exatamente como antes (meta_botoes fica nulo; "sem botões" é o padrão).
-- Nada liga envio: salvar/vincular deixam a regra desligada; só "Ativar" (ação do dono, já existente) liga.
set local lock_timeout = '2s';

alter table mensageria_interna.whatsapp_regras_evento add column meta_botoes text[];
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_meta_botoes_check
  check (meta_botoes is null or (cardinality(meta_botoes) between 1 and 3 and evento_codigo like 'COBRANCA\_%'));

-- Variáveis das mensagens de cobrança (contexto "pacotes"), para o editor aceitar as tags
insert into public.mensageria_variaveis_catalogo(codigo, label, contextos, tipo, exemplo, obrigatoria, tratamento_ausencia, descricao_fonte) values
  ('NOME_CLIENTE','Nome do cliente (cobrança)','{pacotes}','texto','Mariana',false,'erro','Primeiro nome do cliente.'),
  ('VALOR_TOTAL','Total em aberto do cliente','{pacotes}','moeda','R$ 176,00',false,'erro','Soma das dívidas vencidas.'),
  ('QTD_PENDENCIAS','Quantidade de pendências','{pacotes}','numero','2',false,'erro','Quantas dívidas somam o total.'),
  ('DATA_VENCIMENTO_MAIS_ANTIGO','Vencimento mais antigo','{pacotes}','data','15/12/2026',false,'erro','Data da dívida mais antiga.'),
  ('DATA_VENCIMENTO','Vencimento do ciclo do pacote','{pacotes}','data','15/12/2026',false,'erro','Data âncora do ciclo.')
on conflict (codigo) do nothing;

create function pg_temp.troca_uma_vez(t text, de text, para text) returns text language plpgsql as $f$
begin
  if (length(t) - length(replace(t, de, ''))) / length(de) <> 1 then raise exception 'trecho nao encontrado exatamente uma vez: %', left(de, 80); end if;
  return replace(t, de, para);
end $f$;

do $m$
declare v text; v_oid oid := 'mensageria_interna.whatsapp_admin_automacoes(uuid,uuid,text,jsonb)'::regprocedure;
begin
  if md5((select prosrc from pg_proc where oid = v_oid)) <> 'cc13b40f0aba1acf90d075a803038397' then
    raise exception 'whatsapp_admin_automacoes mudou desde a versao homologada; revisar antes de aplicar';
  end if;
  v := pg_get_functiondef(v_oid);
  -- consultar devolve os botões da regra
  v := pg_temp.troca_uma_vez(v, $a$re.hora_local,re.janela_inicio,re.janela_fim,re.servico_banho_id$a$, $a$re.hora_local,re.janela_inicio,re.janela_fim,re.servico_banho_id,re.meta_botoes$a$);
  -- salvar: aceita os 4 eventos de cobrança
  v := pg_temp.troca_uma_vez(v, $a$'PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then$a$,
    $a$'PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO',
      'COBRANCA_PACOTE_LEMBRETE','COBRANCA_PACOTE_VENCIMENTO','COBRANCA_DIVIDA_DIARIA','COBRANCA_RESPOSTA_RECEBIDA') then$a$);
  -- salvar: valida os rótulos dos botões (só cobrança, 1 a 3, até 25 letras cada; a resposta automática não tem botões)
  v := pg_temp.troca_uma_vez(v, $a$select d.id,btrim(d.texto),e.contexto into versao,texto,contexto$a$,
    $a$if jsonb_typeof(p_dados->'botoes') is not null and jsonb_typeof(p_dados->'botoes') <> 'null' and (
      evento not like 'COBRANCA\_%' or evento = 'COBRANCA_RESPOSTA_RECEBIDA' or jsonb_typeof(p_dados->'botoes') <> 'array'
      or jsonb_array_length(p_dados->'botoes') not between 1 and 3
      or exists (select 1 from jsonb_array_elements(p_dados->'botoes') b where jsonb_typeof(b) <> 'string' or char_length(btrim(b#>>'{}')) not between 1 and 25)
    ) then raise exception using errcode='22023',message='BOTOES_INVALIDOS'; end if;
    select d.id,btrim(d.texto),e.contexto into versao,texto,contexto$a$);
  v := pg_temp.troca_uma_vez(v, $a$hora_local,janela_inicio,janela_fim,servico_banho_id)$a$, $a$hora_local,janela_inicio,janela_fim,servico_banho_id,meta_botoes)$a$);
  v := pg_temp.troca_uma_vez(v, $a$(p_dados->>'janela_fim')::time,(p_dados->>'servico_banho_id')::uuid)$a$,
    $a$(p_dados->>'janela_fim')::time,(p_dados->>'servico_banho_id')::uuid,
      (select array_agg(btrim(b.v#>>'{}') order by b.n) from jsonb_array_elements(case when jsonb_typeof(p_dados->'botoes') = 'array' then p_dados->'botoes' end) with ordinality as b(v,n)))$a$);
  v := pg_temp.troca_uma_vez(v, $a$janela_fim=excluded.janela_fim,servico_banho_id=excluded.servico_banho_id,$a$,
    $a$janela_fim=excluded.janela_fim,servico_banho_id=excluded.servico_banho_id,meta_botoes=excluded.meta_botoes,$a$);
  execute v;
end $m$;

-- Ativar (ação do dono): aceita os eventos de cobrança e exige que os botões da regra sejam os mesmos que a Edge conferiu na Meta.
do $m$
declare v_def text; v_pub text;
begin
  if md5((select prosrc from pg_proc where oid = 'mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text)'::regprocedure)) <> '4e6f5d0055e879ac72eb12a11a3cc51b' then
    raise exception 'whatsapp_ativar_modelo_verificado mudou desde a versao homologada; revisar antes de aplicar';
  end if;
  drop function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text);
  create function mensageria_interna.whatsapp_ativar_modelo_verificado(
    p_empresa uuid,p_unidade uuid,p_rascunho uuid,p_evento text,p_meta_id text,p_meta_nome text,p_meta_corpo text,p_botoes text[] default null
  ) returns boolean language plpgsql security definer set search_path='' set lock_timeout='2s' as $f$
  declare instante timestamptz:=clock_timestamp();
  begin
    if not mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa,p_unidade) and not exists(select 1 from mensageria_interna.whatsapp_outbox_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.modo='comercial') then return false;end if;
    if p_evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO',
      'COBRANCA_PACOTE_LEMBRETE','COBRANCA_PACOTE_VENCIMENTO','COBRANCA_DIVIDA_DIARIA','COBRANCA_RESPOSTA_RECEBIDA') then
      return false;
    end if;
    update mensageria_interna.whatsapp_regras_evento r set
      validada_em=instante,lote_ativo_desde=instante
    where (r.empresa_id,r.unidade_id,r.evento_codigo,r.modelo_rascunho_id)=(p_empresa,p_unidade,p_evento,p_rascunho)
      and r.meta_template_id=p_meta_id and r.meta_nome=p_meta_nome and r.meta_idioma='pt_BR' and r.meta_corpo=p_meta_corpo
      and r.meta_botoes is not distinct from p_botoes
      and r.lote_ativo_desde is null and r.janela_inicio<r.janela_fim
      and (p_evento<>'RESUMO_USO_PACOTE' or exists (
        select 1 from public.servicos s where s.id=r.servico_banho_id and s.ativo
      ));
    return found;
  end;
  $f$;
  revoke all on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text,text[]) from public,anon,authenticated,service_role;
  grant execute on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text,text[]) to service_role;
  -- Produção também tem o atalho público; no HML ele não existe.
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'mensageria_ativar_modelo_verificado') then
    drop function public.mensageria_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text);
    create function public.mensageria_ativar_modelo_verificado(
      p_empresa uuid,p_unidade uuid,p_rascunho uuid,p_evento text,p_meta_id text,p_meta_nome text,p_meta_corpo text,p_botoes text[] default null
    ) returns boolean language plpgsql security invoker set search_path='' as $f$
      begin
        return mensageria_interna.whatsapp_ativar_modelo_verificado(p_empresa,p_unidade,p_rascunho,p_evento,p_meta_id,p_meta_nome,p_meta_corpo,p_botoes);
      end;
    $f$;
    revoke all on function public.mensageria_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text,text[]) from public,anon,authenticated,service_role;
    grant execute on function public.mensageria_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text,text[]) to service_role;
  end if;
end $m$;
