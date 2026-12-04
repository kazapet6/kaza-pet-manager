-- Diagnóstico somente leitura para ativação dos quatro eventos de pacote.
-- Não habilita regras, não altera dados e não envia WhatsApp.
-- A captura existente de RESUMO_USO_PACOTE permanece intocada.
with desejados(evento_codigo) as (
 values ('PACOTE_CONTRATADO'),('PACOTE_ATIVADO'),
        ('ULTIMO_BANHO_PACOTE'),('PACOTE_RENOVADO')
), regras as (
 select evento_codigo,meta_template_id,meta_nome,meta_idioma,validada_em,lote_ativo_desde
 from mensageria_interna.whatsapp_regras_evento
)
select d.evento_codigo,
 case
  when r.evento_codigo is null then 'SEM_REGRA_INTERNA'
  when r.meta_template_id is null or r.meta_nome is null then 'SEM_TEMPLATE_META'
  when r.validada_em is null then 'NAO_VALIDADO'
  when r.lote_ativo_desde is null then 'DESATIVADO'
  else 'PRONTO_PARA_HOMOLOGAR'
 end as situacao,
 r.meta_nome,r.meta_idioma,r.validada_em,r.lote_ativo_desde
from desejados d left join regras r using(evento_codigo)
order by d.evento_codigo;

-- Eventos operacionais realmente persistidos, sem dados pessoais.
select tipo,count(*) as quantidade
from public.contrato_eventos
where tipo in ('contrato_criado','ciclo_materializado',
 'pagamento_integral_ciclo','contrato_renovado')
group by tipo order by tipo;

-- Detecta possíveis envios duplicados de mesma ocorrência.
select evento_codigo,ocorrencia,count(*) as quantidade
from mensageria_interna.whatsapp_outbox_eventos
where evento_codigo in ('PACOTE_CONTRATADO','PACOTE_ATIVADO',
 'ULTIMO_BANHO_PACOTE','PACOTE_RENOVADO','RESUMO_USO_PACOTE')
group by evento_codigo,ocorrencia having count(*)>1;
