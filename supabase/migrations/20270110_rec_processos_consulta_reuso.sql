-- Recrutamento › consulta processual (Escavador): reaproveitar a última consulta paga.
--
-- Quando a IA falha (ex.: sem crédito no provedor) ou o prompt muda, a edge function processos-consulta pode
-- refazer só a contagem e o resumo com os processos já gravados ({ reusar: true }), sem consultar o Escavador
-- de novo (cada consulta custa crédito). Para isso rec_processos_consulta_dados passa a devolver também a
-- última consulta da candidatura que tem os processos gravados ('ultima': id, dados, quantidade_api).
-- Continua só para service_role.

create or replace function public.rec_processos_consulta_dados(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r dp_rh.rec_candidaturas%rowtype;
  c dp_rh.rec_processos_ia_config%rowtype;
  u jsonb;
begin
  select * into r from dp_rh.rec_candidaturas where id = p_id;
  if not found then raise exception 'candidatura não encontrada'; end if;
  select * into c from dp_rh.rec_processos_ia_config where id = 1;
  select jsonb_build_object('id', q.id, 'dados', q.dados, 'quantidade_api', q.quantidade_api)
    into u
    from dp_rh.rec_processos_consultas q
   where q.candidatura_id = p_id and q.dados is not null
   order by q.criado_em desc, q.id desc
   limit 1;
  return jsonb_build_object(
    'nome', r.nome,
    'cpf', regexp_replace(coalesce(r.cpf, ''), '\D', '', 'g'),
    'processos_atual', r.processos,
    'prompt', c.prompt, 'max_chars', c.max_chars, 'modelo', c.modelo,
    'ultima', u);
end $$;

revoke all on function public.rec_processos_consulta_dados(uuid) from public, anon, authenticated;
grant execute on function public.rec_processos_consulta_dados(uuid) to service_role;
