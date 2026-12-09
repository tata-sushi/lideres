-- ══════════════════════════════════════════════════════════════════════════
-- Controle de Escala › Elaboração: o que a pessoa está elaborando fica guardado
-- Período (início/término), particularidades do período e opção da folga de
-- aniversário, por pessoa e por regra, para não se perderem ao recarregar a
-- página. É só o "em andamento": o rascunho salvo continua em dp_rh.escala_elab.
-- ══════════════════════════════════════════════════════════════════════════

create table if not exists dp_rh.escala_elab_estado (
  regra_id      bigint not null references dp_rh.escala_regra(id) on delete cascade,
  matricula     text not null,
  params        jsonb not null default '{}'::jsonb,
  atualizado_em timestamptz,
  atualizado_por text,
  primary key (regra_id, matricula)
);
alter table dp_rh.escala_elab_estado enable row level security;
revoke all on dp_rh.escala_elab_estado from public, anon, authenticated;

do $$
begin
  if to_regnamespace('registro') is not null then
    execute 'create or replace trigger carimbar_atualizacao before insert or update on dp_rh.escala_elab_estado for each row execute function registro.carimbar_atualizacao()';
    execute $t$create or replace trigger registrar_movimentacao after insert or update or delete on dp_rh.escala_elab_estado for each row execute function registro.registrar_movimentacao('regra_id', 'matricula')$t$;
    execute 'create or replace trigger registrar_truncate after truncate on dp_rh.escala_elab_estado for each statement execute function registro.registrar_truncate()';
  end if;
end $$;

create or replace function tata_plus.escala_elab_estado_get(p_regra_id bigint)
returns jsonb language plpgsql stable security definer
set search_path to 'tata_plus', 'dp_rh', 'public' as $$
begin
  if not tata_plus.escala_elab_pode(p_regra_id) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  return (select e.params from dp_rh.escala_elab_estado e
          where e.regra_id = p_regra_id and e.matricula = tata_plus.minha_matricula());
end $$;

create or replace function tata_plus.escala_elab_estado_set(p_regra_id bigint, p_params jsonb)
returns jsonb language plpgsql security definer
set search_path to 'tata_plus', 'dp_rh', 'public' as $$
declare v_mat text := tata_plus.minha_matricula();
begin
  if v_mat is null or not tata_plus.escala_elab_pode(p_regra_id) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  if p_params is null or jsonb_typeof(p_params) <> 'object' or pg_column_size(p_params) > 60000 then
    raise exception 'Dados inválidos.';
  end if;
  insert into dp_rh.escala_elab_estado (regra_id, matricula, params, atualizado_em, atualizado_por)
  values (p_regra_id, v_mat, p_params, now(), tata_plus.meu_nome())
  on conflict (regra_id, matricula) do update set params = excluded.params, atualizado_em = now(), atualizado_por = tata_plus.meu_nome();
  return jsonb_build_object('ok', true);
end $$;

revoke all on function tata_plus.escala_elab_estado_get(bigint), tata_plus.escala_elab_estado_set(bigint, jsonb) from public, anon;
grant execute on function tata_plus.escala_elab_estado_get(bigint), tata_plus.escala_elab_estado_set(bigint, jsonb) to authenticated;
