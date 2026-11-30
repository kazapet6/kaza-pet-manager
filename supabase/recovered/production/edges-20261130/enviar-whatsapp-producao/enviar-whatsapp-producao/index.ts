import { criarEnvioProducao } from './handler.ts'

Deno.serve(criarEnvioProducao(Deno.env))
