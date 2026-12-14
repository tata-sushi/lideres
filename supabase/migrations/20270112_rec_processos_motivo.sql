-- Recrutamento › consulta processual automática: motivo quando não dá certo + nova tentativa ao corrigir o CPF.
--
-- Pedido do RH (14/12/2026): se a consulta automática não puder ser feita (sem CPF, CPF inválido, CPF de
-- outra pessoa no Escavador, falha do Escavador ou da IA), a ficha continua "Não consultado" e o resumo diz o
-- motivo — assim dá para saber por que não deu certo.
--
-- 1) public.rec_processos_consulta_motivo(p_id, p_motivo): grava o motivo no resumo (só service_role). Só mexe
--    em ficha sem consulta e com resumo vazio ou já escrito pela automação (marca 'escavador').
-- 2) gatilho trg_rec_processos_consulta: além da entrevista virar "Aprovado para teste", roda de novo quando o
--    CPF é alterado numa ficha em que a automação já tentou e não preencheu (marca 'escavador').

create or replace function public.rec_processos_consulta_motivo(p_id uuid, p_motivo text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'informe o motivo'; end if;
  update dp_rh.rec_candidaturas
     set processos = 'Não consultado',
         resumo = left(p_motivo, 500),
         processos_fonte = 'escavador',
         processos_consultado_em = now(),
         updated_at = now()
   where id = p_id
     and dp_rh.rec_processos_sem_consulta(processos)
     and (coalesce(btrim(resumo), '') = '' or processos_fonte = 'escavador');
  return found;
end $$;

create or replace function dp_rh.tg_rec_processos_consulta()
returns trigger
language plpgsql
security definer
set search_path = dp_rh, public, pg_temp
as $$
begin
  if NEW.status_entrevista = 'Aprovado para teste'
     and dp_rh.rec_processos_sem_consulta(NEW.processos)
     and (TG_OP = 'INSERT'
          or OLD.status_entrevista is distinct from NEW.status_entrevista
          or (OLD.cpf is distinct from NEW.cpf and NEW.processos_fonte = 'escavador'))   -- CPF corrigido depois de uma tentativa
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
  after insert or update of status_entrevista, cpf on dp_rh.rec_candidaturas
  for each row execute function dp_rh.tg_rec_processos_consulta();

revoke all on function public.rec_processos_consulta_motivo(uuid, text) from public, anon, authenticated;
revoke all on function dp_rh.tg_rec_processos_consulta() from public, anon, authenticated;
grant execute on function public.rec_processos_consulta_motivo(uuid, text) to service_role;
