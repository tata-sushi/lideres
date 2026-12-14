-- Recrutamento › consulta processual automática (Escavador) ao marcar "Aprovado para teste".
--
-- Regra combinada com o RH (14/12/2026):
--   • dispara quando a entrevista passa a "Aprovado para teste" (de hoje em diante, sem retroativo);
--   • só preenche a ficha que está "Não consultado" ou vazia — nunca sobrescreve o que o RH já preencheu;
--   • marca que veio do Escavador (processos_fonte = 'escavador' + data), e a marca sai quando o RH edita.
--
-- 1) dp_rh.rec_candidaturas: processos_fonte e processos_consultado_em (saem no to_jsonb das listagens).
-- 2) dp_rh.rec_processos_ia_config.consulta_automatica: liga/desliga a automação sem migration.
-- 3) dp_rh.rec_processos_consultas.aplicado: se o resultado foi gravado na ficha.
-- 4) public.rec_processos_consulta_dados: devolve também a data da última consulta (reuso sem custo).
-- 5) public.rec_processos_consulta_gravar: grava "aplicado".
-- 6) public.rec_processos_consulta_aplicar: preenche a ficha só se ainda estiver sem consulta (só service_role).
-- 7) public.rec_processos_salvar: edição do RH tira a marca do Escavador (se mudou processos ou resumo).
-- 8) gatilho trg_rec_processos_consulta: chama a edge function processos-consulta (pg_net, portal_secret).

alter table dp_rh.rec_candidaturas
  add column if not exists processos_fonte text,
  add column if not exists processos_consultado_em timestamptz;

alter table dp_rh.rec_processos_ia_config
  add column if not exists consulta_automatica boolean not null default true;

alter table dp_rh.rec_processos_consultas
  add column if not exists aplicado boolean not null default false;

-- ficha sem consulta: vazia, "—" ou "Não consultado"
create or replace function dp_rh.rec_processos_sem_consulta(p text)
returns boolean
language sql
immutable
as $$ select coalesce(btrim(p), '') in ('', '—', 'Não consultado') $$;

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
  select jsonb_build_object('id', q.id, 'dados', q.dados, 'quantidade_api', q.quantidade_api, 'criado_em', q.criado_em)
    into u
    from dp_rh.rec_processos_consultas q
   where q.candidatura_id = p_id and q.dados is not null
   order by q.criado_em desc, q.id desc
   limit 1;
  return jsonb_build_object(
    'nome', r.nome,
    'cpf', regexp_replace(coalesce(r.cpf, ''), '\D', '', 'g'),
    'processos_atual', r.processos,
    'sem_consulta', dp_rh.rec_processos_sem_consulta(r.processos),
    'prompt', c.prompt, 'max_chars', c.max_chars, 'modelo', c.modelo,
    'ultima', u);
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
    (candidatura_id, origem, ok, http_status, creditos_centavos, quantidade_api, tipos, processos, resumo, dados, modelo, erro, aplicado)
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
    left(p->>'erro', 1000),
    coalesce((p->>'aplicado')::boolean, false))
  returning id into v_id;
  return v_id;
end $$;

-- grava o resultado na ficha, só se ela continua sem consulta (o RH pode ter preenchido enquanto a consulta rodava)
create or replace function public.rec_processos_consulta_aplicar(p_id uuid, p_processos text, p_resumo text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if p_processos is null or (p_processos <> 'Nada consta' and p_processos !~ '^Sim: ') then
    raise exception 'processos fora do padrão';
  end if;
  update dp_rh.rec_candidaturas
     set processos = p_processos,
         resumo = case when p_processos = 'Nada consta' then 'Nada Consta' else p_resumo end,
         processos_fonte = 'escavador',
         processos_consultado_em = now(),
         updated_at = now()
   where id = p_id
     and dp_rh.rec_processos_sem_consulta(processos);
  return found;
end $$;

-- mesma função do modal; a única mudança: se o RH alterar processos ou resumo, a ficha deixa de ser "do Escavador"
create or replace function public.rec_processos_salvar(p_id uuid, p_processos text default null, p_resumo text default null)
returns uuid
language plpgsql
security definer
set search_path to 'dp_rh', 'tata_plus', 'public'
as $$
declare
  v_por text := public.rec_porta_botao('editar-candidato');
  v_resumo text := case when p_processos = 'Nada consta' then 'Nada Consta' else p_resumo end;
begin
  update dp_rh.rec_candidaturas
     set processos = p_processos,
         resumo    = v_resumo,
         processos_fonte = case when processos is not distinct from p_processos and resumo is not distinct from v_resumo
                                then processos_fonte end,
         processos_consultado_em = case when processos is not distinct from p_processos and resumo is not distinct from v_resumo
                                        then processos_consultado_em end,
         updated_at = now()
   where id = p_id;
  return p_id;
end $$;

-- gatilho: entrevista virou "Aprovado para teste" e a ficha está sem consulta → consulta em segundo plano
create or replace function dp_rh.tg_rec_processos_consulta()
returns trigger
language plpgsql
security definer
set search_path = dp_rh, public, pg_temp
as $$
begin
  if NEW.status_entrevista = 'Aprovado para teste'
     and (TG_OP = 'INSERT' or OLD.status_entrevista is distinct from NEW.status_entrevista)
     and dp_rh.rec_processos_sem_consulta(NEW.processos)
     and coalesce((select consulta_automatica from dp_rh.rec_processos_ia_config where id = 1), false) then
    begin
      perform net.http_post(
        url := 'https://aoqsbusfrffapjglpqjk.supabase.co/functions/v1/processos-consulta?k='
               || (select valor from dp_rh.agente_config where chave = 'portal_secret'),
        body := jsonb_build_object('id', NEW.id, 'origem', 'automatico'),
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 150000);
    exception when others then
      raise warning 'processos-consulta: não foi possível agendar a consulta (%)', sqlerrm;   -- nunca trava o salvamento
    end;
  end if;
  return NEW;
end $$;

drop trigger if exists trg_rec_processos_consulta on dp_rh.rec_candidaturas;
create trigger trg_rec_processos_consulta
  after insert or update of status_entrevista on dp_rh.rec_candidaturas
  for each row execute function dp_rh.tg_rec_processos_consulta();

revoke all on function dp_rh.rec_processos_sem_consulta(text) from public, anon, authenticated;
revoke all on function dp_rh.tg_rec_processos_consulta() from public, anon, authenticated;
revoke all on function public.rec_processos_consulta_dados(uuid) from public, anon, authenticated;
revoke all on function public.rec_processos_consulta_gravar(jsonb) from public, anon, authenticated;
revoke all on function public.rec_processos_consulta_aplicar(uuid, text, text) from public, anon, authenticated;
grant execute on function public.rec_processos_consulta_dados(uuid) to service_role;
grant execute on function public.rec_processos_consulta_gravar(jsonb) to service_role;
grant execute on function public.rec_processos_consulta_aplicar(uuid, text, text) to service_role;
revoke all on function public.rec_processos_salvar(uuid, text, text) from public, anon;
grant execute on function public.rec_processos_salvar(uuid, text, text) to authenticated, service_role;
