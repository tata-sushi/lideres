-- Escala › Elaboração: o Programar passa a gravar também o HORÁRIO LIVRE da célula
-- ({ s:'T', m:[[entrada, saída], …] }), digitado na grade ou vindo de uma escala importada.
-- O resto da função é o mesmo de 20270102_escala_elab_programar.sql.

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
        if jsonb_typeof(v_cel -> 'm') = 'array' then
          -- horário livre (digitado na célula ou vindo de escala importada): até 3 períodos HH:MM
          v_m := case when jsonb_array_length(v_cel -> 'm') between 1 and 3 and not exists (
                        select 1 from jsonb_array_elements(v_cel -> 'm') x
                        where jsonb_typeof(x) <> 'array' or jsonb_array_length(x) <> 2
                           or (x ->> 0) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or (x ->> 1) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')
                      then v_cel -> 'm' end;
        elsif v_cel ->> 't' = 'j:sab' then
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

-- o botão passou a se chamar "Compartilhar escala" na tela (o id continua programar-escala)
update tata_plus.governanca_abas set label = 'Compartilhar escala' where aba_id = 'governanca-app-escala::programar-escala';
