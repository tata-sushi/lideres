-- Programação › Editar semana: além de gravar o padrão semanal (escala_padrao_set), o que foi editado passa a
-- valer na SEMANA QUE ESTÁ NA TELA. Antes, o padrão não aparecia quando os dias da semana tinham sido lançados
-- à mão ou compartilhados pela Elaboração (origem 'manual'), porque o padrão nunca sobrescreve esses dias.
--   p_inicio = segunda da semana na tela · p_desde = "vale a partir de" (dias antes dele não mudam)
--   p_dias   = 7 células da semana: [{ dia_semana: 0=Seg..6=Dom, folga, marcacoes: [{entrada, saida}] }]
-- Célula sem horário e sem folga não altera o dia. Acesso: botão editar-semana + poder gerir a pessoa.
create or replace function tata_plus.escala_semana_aplicar(p_matricula text, p_inicio date, p_desde date, p_dias jsonb)
returns jsonb language plpgsql security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare x jsonb; d date; v_un text; v_marc jsonb; v_folga boolean; v_tipo text; n int := 0; v_ds int;
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala') and tata_plus.pode_botao('governanca-app-escala::editar-semana')) then
    raise exception 'sem permissão para esta ação' using errcode = '42501';
  end if;
  if not tata_plus.escala_pode_gerir_de(p_matricula) then raise exception 'Sem permissão' using errcode = '42501'; end if;
  if p_inicio is null or jsonb_typeof(p_dias) is distinct from 'array' or jsonb_array_length(p_dias) > 7 then
    raise exception 'Semana inválida.';
  end if;
  select unidade into v_un from tata_plus.profiles where matricula = p_matricula;
  for x in select * from jsonb_array_elements(p_dias) loop
    v_ds := (x ->> 'dia_semana')::int;
    if v_ds is null or v_ds < 0 or v_ds > 6 then continue; end if;
    d := p_inicio + v_ds;
    if p_desde is not null and d < p_desde then continue; end if;
    v_folga := coalesce((x ->> 'folga')::boolean, false);
    v_marc := null;
    if not v_folga then
      select jsonb_agg(jsonb_build_object('entrada', m ->> 'entrada', 'saida', m ->> 'saida') order by o) into v_marc
      from jsonb_array_elements(case when jsonb_typeof(x -> 'marcacoes') = 'array' then x -> 'marcacoes' else '[]'::jsonb end) with ordinality t(m, o)
      where o <= 3 and (m ->> 'entrada') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]' and (m ->> 'saida') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]';
      if v_marc is null then continue; end if;   -- dia sem horário e sem folga: não mexe
    end if;
    -- folga: mantém o tipo que o dia já tinha (Folga Feriado, Banco de Horas…); senão, "Folga"
    v_tipo := case when v_folga then coalesce((select e.folga_tipo from dp_rh.escala_dias e where e.matricula = p_matricula and e.data = d and e.folga), 'Folga') end;
    insert into dp_rh.escala_dias (matricula, data, unidade, entrada, saida, folga, origem, marcacoes, folga_tipo)
    values (p_matricula, d, v_un, left(v_marc -> 0 ->> 'entrada', 5)::time, left(v_marc -> 0 ->> 'saida', 5)::time, v_folga, 'manual', v_marc, v_tipo)
    on conflict (matricula, data) do update
      set entrada = excluded.entrada, saida = excluded.saida, folga = excluded.folga, unidade = excluded.unidade,
          origem = 'manual', plano_id = null, marcacoes = excluded.marcacoes, folga_tipo = excluded.folga_tipo, atualizado_em = now();
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'dias', n);
end $function$;
revoke all on function tata_plus.escala_semana_aplicar(text, date, date, jsonb) from public, anon;
grant execute on function tata_plus.escala_semana_aplicar(text, date, date, jsonb) to authenticated;
