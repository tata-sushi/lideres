-- Escala › Elaboração: o líder passa a alterar a regra do departamento do time dele (decisão do dono, 01/12/2026).
-- Fica travado só o primeiro bloco de Parâmetros de jornada (horas, tolerância, dias seguidos, feriado,
-- intervalos e formato): para quem não é admin, o servidor mantém o que já estava gravado nesses campos.
-- Criar regra continua só para admin. O acesso do líder é o de sempre: página, botão elaborar-escala e
-- time no departamento da regra (escala_elab_pode).

create or replace function tata_plus.escala_elab_regra_salvar(p_id bigint, p_unidade text, p_departamento text, p_params jsonb)
returns jsonb language plpgsql security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare v_id bigint; v_adm boolean := tata_plus.escala_sou_admin(); v_old jsonb; v_par jsonb := p_params;
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::elaborar-escala')
          and (v_adm or (p_id is not null and tata_plus.escala_elab_pode(p_id)))) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  if p_params is null or jsonb_typeof(p_params) <> 'object' or pg_column_size(p_params) > 100000 then
    raise exception 'Regra inválida.';
  end if;
  if jsonb_typeof(p_params -> 'turnos') is distinct from 'object' or jsonb_typeof(p_params -> 'equipes') is distinct from 'object'
     or p_params -> 'turnos' = '{}'::jsonb or p_params -> 'equipes' = '{}'::jsonb then
    raise exception 'A regra precisa de pelo menos um turno e uma equipe.';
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
    values (p_unidade, p_departamento, p_departamento || ' – ' || p_unidade, p_params, now(), tata_plus.meu_nome())
    returning id into v_id;
  else
    if not v_adm then
      -- bloco travado: vale o que já estava gravado; do que veio da tela só entram as jornadas especiais
      select coalesce(params -> 'jornada', '{}'::jsonb) into v_old from dp_rh.escala_regra where id = p_id;
      v_par := jsonb_set(p_params, '{jornada}',
        (coalesce(v_old, '{}'::jsonb) - 'especiais' - 'especiais_usa')
        || coalesce((select jsonb_object_agg(k, v) from jsonb_each(coalesce(p_params -> 'jornada', '{}'::jsonb)) e(k, v)
                     where k in ('especiais', 'especiais_usa')), '{}'::jsonb));
    end if;
    update dp_rh.escala_regra set params = v_par, atualizado_em = now(), atualizado_por = tata_plus.meu_nome()
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Regra não encontrada.'; end if;
    delete from dp_rh.escala_regra_pessoa rp where rp.regra_id = v_id and not (v_par -> 'equipes') ? rp.equipe;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

create or replace function tata_plus.escala_elab_regra_abrir(p_regra_id bigint)
returns jsonb language plpgsql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare r dp_rh.escala_regra; v_adm boolean := tata_plus.escala_sou_admin();
begin
  if not tata_plus.escala_elab_pode(p_regra_id) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  select * into r from dp_rh.escala_regra where id = p_regra_id;
  return jsonb_build_object('id', r.id, 'unidade', r.unidade, 'departamento', r.departamento, 'nome', r.nome,
    'params', r.params, 'pode_editar', true, 'pode_jornada', v_adm,
    'pessoas', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('matricula', p.matricula, 'nome', p.nome,
               'equipe', rp.equipe, 'subequipe', rp.subequipe,
               'sugere', tata_plus.escala_elab_sugere__int(p.matricula, p.lider, p.cargo))) order by p.nome)
      from tata_plus.profiles p
      left join dp_rh.escala_regra_pessoa rp on rp.regra_id = r.id and rp.matricula = p.matricula
      where p.status = 'Ativo' and p.unidade = r.unidade and p.departamento = r.departamento
        and (v_adm or exists (select 1 from tata_plus.escala_meu_time() t where t.matricula = p.matricula))), '[]'::jsonb));
end $function$;
