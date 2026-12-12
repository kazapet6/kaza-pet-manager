-- ENSAIO Etapa 2c (só HML): editor da Mensageria com botões de resposta rápida + regressão dos eventos que já existiam.
-- TUDO é desfeito no fim (raise exception). Resultado: lista "OK ..." por verificação; "FALHA" = problema.
do $t$
declare v text := ''; emp uuid := '9fe00000-0000-4000-8000-000000000001'; uni uuid := '9fc00000-0000-4000-8000-000000000001'; uid uuid := (select id from auth.users limit 1);
  r jsonb; rg mensageria_interna.whatsapp_regras_evento; rasc uuid; ok boolean; ativou boolean; ligada boolean;
  d jsonb := jsonb_build_object('janela_inicio','09:00','janela_fim','11:00','meta_nome','cobranca_divida_diaria','meta_idioma','pt_BR','meta_template_id','1234567890','versao','1','evento','COBRANCA_DIVIDA_DIARIA');
  texto text := 'Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Identificamos {{QTD_PENDENCIAS}} pendência(s) em aberto, no total de {{VALOR_TOTAL}}, a mais antiga com vencimento em {{DATA_VENCIMENTO_MAIS_ANTIGO}}.';
  eventos text[] := array['COBRANCA_DIVIDA_DIARIA','COBRANCA_PACOTE_LEMBRETE','COBRANCA_PACOTE_VENCIMENTO','COBRANCA_RESPOSTA_RECEBIDA','PACOTE_ATIVADO','PACOTE_RENOVADO','ULTIMO_BANHO_PACOTE'];
  e text; n int := 0;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated', 'app_metadata', jsonb_build_object('role','internal','whatsapp_admin',true))::text, true);
  insert into mensageria_interna.acessos_unidades(usuario_id, empresa_id, unidade_id) values (uid, emp, uni) on conflict do nothing;
  -- rascunhos publicados (um por evento) para o editor
  foreach e in array eventos loop
    n := n + 1;
    insert into mensageria_interna.whatsapp_editor_rascunhos(empresa_id, unidade_id, evento_codigo, nome, versao, texto, operador_id)
      values (emp, uni, e, 'ensaio ' || e, 1, case when e = 'COBRANCA_DIVIDA_DIARIA' then texto
        when e = 'COBRANCA_RESPOSTA_RECEBIDA' then 'Olá, {{NOME_CLIENTE}}! Recebemos sua resposta sobre a cobrança.'
        when e like 'COBRANCA%' then 'Olá, {{NOME_CLIENTE}}! O pagamento de {{VALOR_PACOTE}} vence em {{DATA_VENCIMENTO}}.'
        else 'Olá, {{NOME_TUTOR}}. Atualização do seu pacote.' end, uid) returning id into rasc;
    insert into mensageria_interna.whatsapp_editor_publicacoes(rascunho_id, operador_id) values (rasc, uid);
  end loop;
  -- 1) cobrança diária com 2 botões
  r := mensageria_interna.whatsapp_admin_automacoes(emp, uni, 'salvar', d || jsonb_build_object('botoes', jsonb_build_array('Desconheço esta cobrança','Falar com a equipe')));
  select * into rg from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,'COBRANCA_DIVIDA_DIARIA');
  v := v || case when rg.meta_botoes = array['Desconheço esta cobrança','Falar com a equipe'] and r->>'ativo' = 'false' and rg.lote_ativo_desde is null
    and rg.meta_corpo like 'Olá, {{1}}!%{{2}}%{{3}}%{{4}}%' then 'OK ' else 'FALHA ' || coalesce(rg.meta_corpo,'') || ' ' end || 'salvar_cobranca_com_2_botoes_e_regra_desligada; ';
  v := v || case when (select x->'meta_botoes' from jsonb_array_elements(mensageria_interna.whatsapp_admin_automacoes(emp, uni, 'consultar', '{}')->'regras') x where x->>'evento_codigo' = 'COBRANCA_DIVIDA_DIARIA') = '["Desconheço esta cobrança", "Falar com a equipe"]'::jsonb then 'OK ' else 'FALHA ' end || 'consultar_devolve_botoes; ';
  -- 2) botões inválidos são recusados
  ok := true;
  foreach e in array array['COBRANCA_DIVIDA_DIARIA|4 botoes','COBRANCA_DIVIDA_DIARIA|26 letras','COBRANCA_DIVIDA_DIARIA|texto','COBRANCA_DIVIDA_DIARIA|vazio','COBRANCA_RESPOSTA_RECEBIDA|resposta','PACOTE_ATIVADO|antigo'] loop
    begin
      perform mensageria_interna.whatsapp_admin_automacoes(emp, uni, 'salvar', d || jsonb_build_object('evento', split_part(e,'|',1), 'botoes',
        case split_part(e,'|',2) when '4 botoes' then '["a","b","c","d"]'::jsonb when '26 letras' then to_jsonb(array[repeat('x',26)]) when 'texto' then '"abc"'::jsonb when 'vazio' then '[""]'::jsonb else '["ok"]'::jsonb end));
      ok := false;
    exception when others then if sqlerrm <> 'BOTOES_INVALIDOS' then ok := false; end if; end;
  end loop;
  v := v || case when ok then 'OK ' else 'FALHA ' end || 'botoes_invalidos_recusados(4,26letras,texto,vazio,resposta,evento_antigo); ';
  -- 3) sem botões continua igual (eventos novos e antigos)
  r := mensageria_interna.whatsapp_admin_automacoes(emp, uni, 'salvar', d || jsonb_build_object('evento','COBRANCA_RESPOSTA_RECEBIDA','meta_nome','cobranca_resposta_recebida'));
  select * into rg from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,'COBRANCA_RESPOSTA_RECEBIDA');
  v := v || case when rg.meta_botoes is null and rg.meta_corpo = 'Olá, {{1}}! Recebemos sua resposta sobre a cobrança.' then 'OK ' else 'FALHA ' end || 'resposta_automatica_sem_botoes; ';
  ok := true;
  foreach e in array array['PACOTE_ATIVADO','PACOTE_RENOVADO','ULTIMO_BANHO_PACOTE'] loop
    r := mensageria_interna.whatsapp_admin_automacoes(emp, uni, 'salvar', d || jsonb_build_object('evento', e, 'meta_nome', lower(e)));
    select * into rg from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,e);
    if rg.meta_botoes is not null or rg.meta_corpo not like 'Olá, {{1}}.%' or rg.lote_ativo_desde is not null then ok := false; end if;
  end loop;
  v := v || case when ok then 'OK ' else 'FALHA ' end || 'eventos_antigos_salvam_como_antes_sem_botoes; ';
  -- 4) ativar: exige os mesmos botões; eventos antigos continuam ativando sem botões
  insert into mensageria_interna.whatsapp_outbox_config(empresa_id, unidade_id, modo) values (emp, uni, 'comercial') on conflict do nothing;
  select * into rg from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,'COBRANCA_DIVIDA_DIARIA');
  v := v || case when not mensageria_interna.whatsapp_ativar_modelo_verificado(emp, uni, rasc, 'COBRANCA_DIVIDA_DIARIA', '1234567890', 'cobranca_divida_diaria', rg.meta_corpo)
    and not mensageria_interna.whatsapp_ativar_modelo_verificado(emp, uni, rasc, 'COBRANCA_DIVIDA_DIARIA', '1234567890', 'cobranca_divida_diaria', rg.meta_corpo, array['Falar com a equipe'])
    then 'OK ' else 'FALHA ' end || 'ativar_recusa_botoes_diferentes_ou_ausentes; ';
  ativou := mensageria_interna.whatsapp_ativar_modelo_verificado(emp, uni, rg.modelo_rascunho_id, 'COBRANCA_DIVIDA_DIARIA', '1234567890', 'cobranca_divida_diaria', rg.meta_corpo, array['Desconheço esta cobrança','Falar com a equipe']);
  select lote_ativo_desde is not null into ligada from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,'COBRANCA_DIVIDA_DIARIA');
  v := v || case when ativou and ligada then 'OK ' else 'FALHA ' end || 'ativar_com_botoes_corretos; ';
  select * into rg from mensageria_interna.whatsapp_regras_evento where (empresa_id,unidade_id,evento_codigo) = (emp,uni,'PACOTE_ATIVADO');
  v := v || case when mensageria_interna.whatsapp_ativar_modelo_verificado(emp, uni, rg.modelo_rascunho_id, 'PACOTE_ATIVADO', '1234567890', 'pacote_ativado', rg.meta_corpo) then 'OK ' else 'FALHA ' end || 'ativar_evento_antigo_igual_a_antes; ';
  raise exception using message = 'ENSAIO 2C: ' || v;
end $t$;
