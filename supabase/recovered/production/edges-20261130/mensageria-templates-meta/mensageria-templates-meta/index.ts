import { criarConsultaTemplates } from './handler.ts'

Deno.serve(criarConsultaTemplates(Deno.env))
