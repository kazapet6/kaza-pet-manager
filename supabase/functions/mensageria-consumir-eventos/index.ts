import { criarConsumidorEventos } from './handler.ts'

Deno.serve(criarConsumidorEventos(Deno.env))
