-- Escala › Elaboração: o líder também cria regra (decisão do dono, 01/12/2026), só para departamento em que
-- tem gente do time dele. O bloco travado de Parâmetros de jornada entra com o padrão do RH (quem ajusta é o admin).

create or replace function tata_plus.escala_elab_deptos()
returns jsonb language plpgsql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare v_adm boolean := tata_plus.escala_sou_admin();
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::elaborar-escala')
          and tata_plus.escala_pode_gerir()) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('unidade', x.unidade, 'departamento', x.departamento, 'pessoas', x.n)
                     order by x.unidade, x.departamento)
    from (select p.unidade, p.departamento, count(*) n
          from tata_plus.profiles p
          where p.status = 'Ativo' and coalesce(p.unidade, '') <> '' and coalesce(p.departamento, '') <> ''
            and not exists (select 1 from dp_rh.escala_regra r where r.unidade = p.unidade and r.departamento = p.departamento)
            and (v_adm or exists (select 1 from tata_plus.escala_meu_time() t where t.matricula = p.matricula))
          group by 1, 2) x), '[]'::jsonb);
end $function$;

create or replace function tata_plus.escala_elab_depto_pessoas(p_unidade text, p_departamento text)
returns jsonb language plpgsql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare v_adm boolean := tata_plus.escala_sou_admin();
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::elaborar-escala')
          and tata_plus.escala_pode_gerir()) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('matricula', p.matricula, 'nome', p.nome,
             'sugere', tata_plus.escala_elab_sugere__int(p.matricula, p.lider, p.cargo))) order by p.nome)
    from tata_plus.profiles p
    where p.status = 'Ativo' and p.unidade = p_unidade and p.departamento = p_departamento
      and (v_adm or exists (select 1 from tata_plus.escala_meu_time() t where t.matricula = p.matricula))), '[]'::jsonb);
end $function$;

create or replace function tata_plus.escala_elab_regra_salvar(p_id bigint, p_unidade text, p_departamento text, p_params jsonb)
returns jsonb language plpgsql security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare v_id bigint; v_adm boolean := tata_plus.escala_sou_admin(); v_old jsonb; v_par jsonb := p_params;
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::elaborar-escala')
          and (v_adm
               or (p_id is not null and tata_plus.escala_elab_pode(p_id))
               or (p_id is null and tata_plus.escala_pode_gerir() and exists (
                     select 1 from tata_plus.profiles p join tata_plus.escala_meu_time() t on t.matricula = p.matricula
                     where p.status = 'Ativo' and p.unidade = p_unidade and p.departamento = p_departamento)))) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  if p_params is null or jsonb_typeof(p_params) <> 'object' or pg_column_size(p_params) > 100000 then
    raise exception 'Regra inválida.';
  end if;
  if jsonb_typeof(p_params -> 'turnos') is distinct from 'object' or jsonb_typeof(p_params -> 'equipes') is distinct from 'object'
     or p_params -> 'turnos' = '{}'::jsonb or p_params -> 'equipes' = '{}'::jsonb then
    raise exception 'A regra precisa de pelo menos um turno e uma equipe.';
  end if;
  if not v_adm then
    -- bloco travado: na regra que já existe vale o gravado; na regra nova, o padrão do RH.
    -- Do que veio da tela só entram as jornadas especiais.
    if p_id is null then
      v_old := '{"semanal":42,"mensal":210,"tolerancia":1,"max_dias_seguidos":5,"feriado_horas":8.4,"intra_min":1,"intra_max":2,"inter_min":11,"dias":"ciclica"}'::jsonb;
    else
      select coalesce(params -> 'jornada', '{}'::jsonb) into v_old from dp_rh.escala_regra where id = p_id;
    end if;
    v_par := jsonb_set(p_params, '{jornada}',
      (coalesce(v_old, '{}'::jsonb) - 'especiais' - 'especiais_usa')
      || coalesce((select jsonb_object_agg(k, v) from jsonb_each(coalesce(p_params -> 'jornada', '{}'::jsonb)) e(k, v)
                   where k in ('especiais', 'especiais_usa')), '{}'::jsonb));
  end if;
  if p_id is null then
    if coalesce(p_unidade, '') = '' or coalesce(p_departamento, '') = '' then raise exception 'Informe a unidade e o departamento.'; end if;
    if not exists (select 1 from tata_plus.profiles p where p.status = 'Ativo' and p.unidade = p_unidade and p.departamento = p_departamento) then
      raise exception 'Não há colaboradores ativos neste departamento.';
    end if;
    if exists (select 1 from dp_rh.escala_regra where unidade = p_unidade and departamento = p_departamento) then
      raise exception 'Este departamento já tem regra.';
    end if;
    insert into dp_rh.escala_regra (unidade, departamento, nome, params, atualizado_em, atualizado_por)
    values (p_unidade, p_departamento, p_departamento || ' – ' || p_unidade, v_par, now(), tata_plus.meu_nome())
    returning id into v_id;
  else
    update dp_rh.escala_regra set params = v_par, atualizado_em = now(), atualizado_por = tata_plus.meu_nome()
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Regra não encontrada.'; end if;
    delete from dp_rh.escala_regra_pessoa rp where rp.regra_id = v_id and not (v_par -> 'equipes') ? rp.equipe;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;
