-- Recrutamento › consulta processual automática pelo CPF (API v2 do Escavador).
--
-- A edge function processos-consulta é chamada só pelo banco (pg_net, com o portal_secret, como as outras
-- rotinas). Para cada candidatura ela consulta os processos pelo CPF, conta por tipo, escreve o resumo no
-- padrão da base (mesmo prompt de dp_rh.rec_processos_ia_config) e grava tudo em dp_rh.rec_processos_consultas.
-- Nesta primeira versão a ficha do candidato NÃO é alterada: as consultas ficam registradas para conferência
-- (fase de teste). O token do Escavador fica no secret ESCAVADOR_API_TOKEN da edge function, nunca no banco.
--
-- 1) dp_rh.rec_processos_consultas — uma linha por consulta: o que veio, quanto custou, a contagem e o resumo.
--    Tem dado de pessoa (partes dos processos): sem leitura direta, só pelas funções.
-- 2) public.rec_processos_consulta_dados(p_id)  — nome, CPF e configuração da IA (só service_role).
-- 3) public.rec_processos_consulta_gravar(p)     — grava a linha da consulta (só service_role).

create table if not exists dp_rh.rec_processos_consultas (
  id                bigserial primary key,
  candidatura_id    uuid not null references dp_rh.rec_candidaturas(id) on delete cascade,
  origem            text not null default 'teste',        -- teste | automatico
  ok                boolean not null default false,
  http_status       int,
  creditos_centavos int,
  quantidade_api    int,                                  -- envolvido_encontrado.quantidade_processos
  tipos             jsonb,                                -- {trabalhista, civel, criminal, transito}
  processos         text,                                 -- 'Sim: Tipo (n), …' | 'Nada consta'
  resumo            text,
  dados             jsonb,                                -- processos em forma enxuta (o que foi para a IA)
  modelo            text,
  erro              text,
  criado_em         timestamptz not null default now()
);
create index if not exists rec_processos_consultas_cand_idx on dp_rh.rec_processos_consultas (candidatura_id, criado_em desc);
alter table dp_rh.rec_processos_consultas enable row level security;
revoke all on dp_rh.rec_processos_consultas from public, anon, authenticated;
revoke all on sequence dp_rh.rec_processos_consultas_id_seq from public, anon, authenticated;

create or replace function public.rec_processos_consulta_dados(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r dp_rh.rec_candidaturas%rowtype;
  c dp_rh.rec_processos_ia_config%rowtype;
begin
  select * into r from dp_rh.rec_candidaturas where id = p_id;
  if not found then raise exception 'candidatura não encontrada'; end if;
  select * into c from dp_rh.rec_processos_ia_config where id = 1;
  return jsonb_build_object(
    'nome', r.nome,
    'cpf', regexp_replace(coalesce(r.cpf, ''), '\D', '', 'g'),
    'processos_atual', r.processos,
    'prompt', c.prompt, 'max_chars', c.max_chars, 'modelo', c.modelo);
end $$;

create or replace function public.rec_processos_consulta_gravar(p jsonb)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_id bigint;
begin
  insert into dp_rh.rec_processos_consultas
    (candidatura_id, origem, ok, http_status, creditos_centavos, quantidade_api, tipos, processos, resumo, dados, modelo, erro)
  values (
    (p->>'candidatura_id')::uuid,
    coalesce(p->>'origem', 'teste'),
    coalesce((p->>'ok')::boolean, false),
    (p->>'http_status')::int,
    (p->>'creditos_centavos')::int,
    (p->>'quantidade_api')::int,
    p->'tipos',
    p->>'processos',
    p->>'resumo',
    p->'dados',
    p->>'modelo',
    left(p->>'erro', 1000))
  returning id into v_id;
  return v_id;
end $$;

revoke all on function public.rec_processos_consulta_dados(uuid) from public, anon, authenticated;
revoke all on function public.rec_processos_consulta_gravar(jsonb) from public, anon, authenticated;
grant execute on function public.rec_processos_consulta_dados(uuid) to service_role;
grant execute on function public.rec_processos_consulta_gravar(jsonb) to service_role;
