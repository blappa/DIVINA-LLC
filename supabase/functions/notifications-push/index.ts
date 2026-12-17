import { traiterRequete } from "./worker.ts";

Deno.serve((request) => traiterRequete(request, (name) => Deno.env.get(name)));
