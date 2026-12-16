-- Recrutamento › aba Processos: padroniza a situação e o texto do "Nada consta" (etapa 2).
-- Antes: a situação estava gravada em ~70 formatos ("Não,0", "Sim,1,Trabalhista", "Sim: Cível (1)"…).
-- Depois: os mesmos 3 formatos que o modal "Fluxo de Etapas" grava hoje:
--   'Nada consta'  (resumo sempre 'Nada Consta')
--   'Sim: Trabalhista (n), Cível (n), Criminal (n), Trânsito (n)'  (só os tipos que existem, nessa ordem)
--   'Não consultado' / 'Remarcar' (não mexe)
-- Os resumos de quem tem processo NÃO são reescritos (sem o PDF, reescrever poderia mudar fatos).
-- Os casos antigos que davam só o total para vários tipos ("Sim,4,Trabalhista/Civil") foram contados pelo
-- resumo, linha a linha, na migração rec_processos_padrao_por_linha (fica só no histórico do banco,
-- não neste repositório, porque é dado de pessoa). Tudo o que muda ganha cópia em rec_candidaturas_processos_bkp.

create table if not exists dp_rh.rec_candidaturas_processos_bkp (
  id        uuid primary key,
  processos text,
  resumo    text,
  salvo_em  timestamptz not null default now()
);
comment on table dp_rh.rec_candidaturas_processos_bkp is
  'Cópia de processos/resumo de dp_rh.rec_candidaturas antes da padronização de 13/12/2026 (para desfazer, se precisar).';
alter table dp_rh.rec_candidaturas_processos_bkp enable row level security;
revoke all on table dp_rh.rec_candidaturas_processos_bkp from public, anon, authenticated;

create temp table _mapa_proc (antigo text primary key, novo text not null);
insert into _mapa_proc (antigo, novo) values
  ('Sim, 4, Criminal', 'Sim: Criminal (4)'),
  ('Sim,1, Criminal', 'Sim: Criminal (1)'),
  ('Sim,1,Civil', 'Sim: Cível (1)'),
  ('Sim,1,Criminal', 'Sim: Criminal (1)'),
  ('Sim,1,Criminal,1,Trabalhista', 'Sim: Trabalhista (1), Criminal (1)'),
  ('Sim,1,Trabalhista', 'Sim: Trabalhista (1)'),
  ('Sim,1,ciminal', 'Sim: Criminal (1)'),
  ('Sim,1,civil', 'Sim: Cível (1)'),
  ('Sim,1,criminal', 'Sim: Criminal (1)'),
  ('Sim,1,trabalhista', 'Sim: Trabalhista (1)'),
  ('Sim,1,trablhista,1,Civil', 'Sim: Trabalhista (1), Cível (1)'),
  ('Sim,12,Civil', 'Sim: Cível (12)'),
  ('Sim,2 ,Civil/trabalhista', 'Sim: Trabalhista (1), Cível (1)'),
  ('Sim,2,1,Civil,Criminal', 'Sim: Cível (1), Criminal (1)'),
  ('Sim,2,Civil', 'Sim: Cível (2)'),
  ('Sim,2,Civil/Trabalhista', 'Sim: Trabalhista (1), Cível (1)'),
  ('Sim,2,Criminal', 'Sim: Criminal (2)'),
  ('Sim,2,Trabalhista', 'Sim: Trabalhista (2)'),
  ('Sim,2,Trabalhista/Civil', 'Sim: Trabalhista (1), Cível (1)'),
  ('Sim,2,Trabalhista/Criminal', 'Sim: Trabalhista (1), Criminal (1)'),
  ('Sim,2,civil/Criminal', 'Sim: Cível (1), Criminal (1)'),
  ('Sim,2,civil/trabalhista', 'Sim: Trabalhista (1), Cível (1)'),
  ('Sim,2,criminal/civil', 'Sim: Cível (1), Criminal (1)'),
  ('Sim,2,trabalhista', 'Sim: Trabalhista (2)'),
  ('Sim,3,Civil', 'Sim: Cível (3)'),
  ('Sim,3,Trabalhista', 'Sim: Trabalhista (3)'),
  ('Sim,3,Trabalhista/Civil/Trânsito', 'Sim: Trabalhista (1), Cível (1), Trânsito (1)'),
  ('Sim,3,civil', 'Sim: Cível (3)'),
  ('Sim,3,criminal', 'Sim: Criminal (3)'),
  ('Sim,3,trabalhista', 'Sim: Trabalhista (3)'),
  ('Sim,4,Criminal', 'Sim: Criminal (4)'),
  ('Sim,4,Trabalhista', 'Sim: Trabalhista (4)'),
  ('Sim,5,Criminal', 'Sim: Criminal (5)'),
  ('Sim,5,Trabalhista', 'Sim: Trabalhista (5)'),
  ('Sim,9,Trabalhista', 'Sim: Trabalhista (9)');

-- cópia de tudo o que vai mudar
insert into dp_rh.rec_candidaturas_processos_bkp (id, processos, resumo)
select c.id, c.processos, c.resumo
  from dp_rh.rec_candidaturas c
 where c.processos in (select antigo from _mapa_proc)
    or c.processos ~* '^não\s*,\s*0$'
    or (c.processos = 'Nada consta'
        and (c.resumo is null or btrim(c.resumo) in ('', '—') or btrim(c.resumo) ilike 'nada consta')
        and c.resumo is distinct from 'Nada Consta')
on conflict (id) do nothing;

-- situação: formato antigo → formato do modal
update dp_rh.rec_candidaturas c set processos = m.novo
  from _mapa_proc m where c.processos = m.antigo;
update dp_rh.rec_candidaturas set processos = 'Nada consta'
 where processos ~* '^não\s*,\s*0$';

-- resumo do Nada consta: sempre o mesmo texto (os que dizem outra coisa, como "CPF inválido", ficam)
update dp_rh.rec_candidaturas set resumo = 'Nada Consta'
 where processos = 'Nada consta'
   and (resumo is null or btrim(resumo) in ('', '—') or btrim(resumo) ilike 'nada consta')
   and resumo is distinct from 'Nada Consta';

drop table _mapa_proc;

-- daqui pra frente o servidor também garante o texto padrão do Nada consta
create or replace function public.rec_processos_salvar(p_id uuid, p_processos text default null, p_resumo text default null)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare v_por text := public.rec_porta_botao('editar-candidato');
begin
  update dp_rh.rec_candidaturas
     set processos = p_processos,
         resumo    = case when p_processos = 'Nada consta' then 'Nada Consta' else p_resumo end,
         updated_at = now()
   where id = p_id;
  return p_id;
end $function$;
revoke all on function public.rec_processos_salvar(uuid, text, text) from public, anon;
grant execute on function public.rec_processos_salvar(uuid, text, text) to authenticated, service_role;
