// Solicitação de confirmação: texto FIXO do modelo kaza_confirmacao_agendamento (aprovado na Meta,
// com os botões Confirmar e Remarcar). Esta tela só mostra; quem gerencia é o administrador.
// O texto abaixo é o que está no Git (solicitacaoTemplateMeta.ts). Em produção o sistema não guarda
// uma cópia lida do modelo; se a Meta alterar o texto lá, conferir aqui.
export const CONFIRMACAO_FIXA = {
  corpo: 'Olá, {{1}}! 🐾\n\nO banho de {{2}} está agendado para {{3}} às {{4}} na KAZA PET.\n\nPodemos confirmar esse horário?',
  botoes: ['Confirmar', 'Remarcar'],
  exemplos: ['Mariana', 'Thor', '24/11/2026', '09:00'],
  etiqueta: 'Texto fixo, gerenciado pelo administrador',
} as const

export function previaConfirmacaoFixa() {
  return CONFIRMACAO_FIXA.corpo.replace(/\{\{(\d)\}\}/g, (_t, n) => CONFIRMACAO_FIXA.exemplos[Number(n) - 1] ?? '')
}
