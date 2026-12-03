-- Escala › Elaboração: PROGRAMAR a escala elaborada (decisão do dono, 03/12/2026).
-- Grava o rascunho salvo em dp_rh.escala_dias, que é de onde a aba Programação e o app do colaborador leem.
--   * Só grava de AMANHÃ em diante (data de São Paulo): o dia de hoje e os passados nunca são sobrescritos.
--   * Os dias futuros do período são sobrescritos, inclusive os que tinham ajuste manual.
--   * O rascunho continua editável: corrige-se na Elaboração e programa-se de novo.
--   * Férias, não admitido e desligado não gravam nada; vagas de extra também não (não têm nome).
-- Acesso: página + botão programar-escala + escala_elab_pode(regra); por pessoa, escala_pode_gerir_de.

insert into tata_plus.governanca_abas (aba_id, pagina_id, label, ordem, ativo, tipo)
select 'governanca-app-escala::programar-escala', 'governanca-app-escala', 'Programar escala', 131, true, 'botao'
where not exists (select 1 from tata_plus.governanca_abas where aba_id = 'governanca-app-escala::programar-escala');

-- quem já elabora passa a poder programar (para o botão novo não nascer escondido para quem usa a tela)
insert into tata_plus.governanca_abas_liberacoes (matricula, aba_id)
select l.matricula, 'governanca-app-escala::programar-escala'
from tata_plus.governanca_abas_liberacoes l
where l.aba_id = 'governanca-app-escala::elaborar-escala'
  and not exists (select 1 from tata_plus.governanca_abas_liberacoes x
                  where x.matricula = l.matricula and x.aba_id = 'governanca-app-escala::programar-escala');

create or replace function tata_plus.escala_elab_programar(p_id bigint, p_simular boolean default false)
returns jsonb language plpgsql security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare
  e dp_rh.escala_elab; r dp_rh.escala_regra;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_mat text; v_lin jsonb; v_dia text; v_cel jsonb; d date; s text; v_un text;
  v_marc jsonb; v_m jsonb; v_tipo text; v_sab jsonb;
  n_pes int := 0; n_grav int := 0; n_pass int := 0; n_troca int := 0; n_fora int := 0; n_semh int := 0; n_ign int := 0;
begin
  select * into e from dp_rh.escala_elab where id = p_id;
  if e.id is null then raise exception 'Rascunho não encontrado.'; end if;
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::programar-escala')
          and tata_plus.escala_elab_pode(e.regra_id)) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  select * into r from dp_rh.escala_regra where id = e.regra_id;
  v_sab := r.params -> 'jornada' -> 'especiais' -> 'sab';

  for v_mat, v_lin in select key, value from jsonb_each(coalesce(e.grade -> 'cel', '{}'::jsonb)) loop
    select p.unidade into v_un from tata_plus.profiles p
      where p.matricula = v_mat and p.status = 'Ativo' and p.unidade = r.unidade and p.departamento = r.departamento;
    if v_un is null or not tata_plus.escala_pode_gerir_de(v_mat) then n_fora := n_fora + 1; continue; end if;
    n_pes := n_pes + 1;
    for v_dia, v_cel in select key, value from jsonb_each(v_lin) loop
      d := v_dia::date; s := v_cel ->> 's';
      if d < e.inicio or d > e.fim then continue; end if;
      if s is null or s in ('FE', 'NA', 'DL') then n_ign := n_ign + 1; continue; end if;
      if d <= v_hoje then n_pass := n_pass + 1; continue; end if;
      v_marc := null; v_tipo := null;
      if s = 'T' then
        if v_cel ->> 't' = 'j:sab' then
          v_m := case when jsonb_typeof(v_sab) = 'array' then jsonb_build_array(v_sab) end;
        else
          v_m := r.params -> 'turnos' -> (v_cel ->> 't') -> 'marc';
        end if;
        if v_m is null or jsonb_typeof(v_m) <> 'array' or jsonb_array_length(v_m) = 0 then n_semh := n_semh + 1; continue; end if;
        select jsonb_agg(jsonb_build_object('entrada', x ->> 0, 'saida', x ->> 1) order by o) into v_marc
          from jsonb_array_elements(v_m) with ordinality t(x, o);
      else
        v_tipo := case s when 'F' then 'Folga' when 'FA' then 'Folga Aniversário' when 'CF' then 'Folga Feriado'
                         when 'BH' then 'Banco de Horas' when 'FX' then 'Loja Fechada' when 'CU' then 'Curso' end;
        if v_tipo is null then n_ign := n_ign + 1; continue; end if;
      end if;
      if exists (select 1 from dp_rh.escala_dias x where x.matricula = v_mat and x.data = d and x.origem = 'manual') then n_troca := n_troca + 1; end if;
      n_grav := n_grav + 1;
      if not p_simular then
        insert into dp_rh.escala_dias (matricula, data, unidade, entrada, saida, folga, origem, marcacoes, folga_tipo)
        values (v_mat, d, v_un, (v_marc -> 0 ->> 'entrada')::time, (v_marc -> 0 ->> 'saida')::time, v_tipo is not null, 'manual', v_marc, v_tipo)
        on conflict (matricula, data) do update
          set entrada = excluded.entrada, saida = excluded.saida, folga = excluded.folga, unidade = excluded.unidade,
              origem = 'manual', plano_id = null, marcacoes = excluded.marcacoes, folga_tipo = excluded.folga_tipo, atualizado_em = now();
      end if;
    end loop;
  end loop;

  if not p_simular then
    update dp_rh.escala_elab set publicado_em = now(), publicado_por = tata_plus.meu_nome() where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'simulado', p_simular, 'a_partir_de', to_char(v_hoje + 1, 'YYYY-MM-DD'),
    'pessoas', n_pes, 'dias_gravados', n_grav, 'dias_passados', n_pass, 'ajustes_trocados', n_troca,
    'pessoas_fora', n_fora, 'sem_horario', n_semh);
end $function$;
revoke all on function tata_plus.escala_elab_programar(bigint, boolean) from public, anon;
grant execute on function tata_plus.escala_elab_programar(bigint, boolean) to authenticated;
