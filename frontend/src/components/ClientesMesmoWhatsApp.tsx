import type { Cliente } from '../types/Cliente'
import Button from './ui/Button'

export function ClientesMesmoWhatsApp({ clientes, salvando, compartilhado, alterar, selecionar }: {
  clientes: Cliente[]
  salvando: boolean
  compartilhado: boolean
  alterar: (valor: boolean) => void
  selecionar: (cliente: Cliente) => void
}) {
  if (!clientes.length) return null
  return <section style={{ display: 'grid', gap: 8 }}>
    <strong role="status">Já existe cadastro com este WhatsApp.</strong>
    {clientes.map(cliente => <Button key={cliente.id} variant="secondary" disabled={salvando}
      onClick={() => selecionar(cliente)}>Selecionar {cliente.nome} ({cliente.id})</Button>)}
    <label>
      <input type="checkbox" checked={compartilhado} disabled={salvando}
        onChange={evento => alterar(evento.target.checked)} />
      Confirmo que o WhatsApp é compartilhado por tutores diferentes.
    </label>
  </section>
}
