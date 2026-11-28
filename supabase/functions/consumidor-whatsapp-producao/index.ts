import { criarConsumidorProducao } from './handler.ts'

Deno.serve(criarConsumidorProducao(Deno.env))
