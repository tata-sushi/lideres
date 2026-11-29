-- Escala › Elaboração: jornadas diferentes (liderança sem controle de horas, administrativo, aprendiz, estagiário).
-- As jornadas e a jornada de cada pessoa ficam nos params da regra (dp_rh.escala_regra.params: jornadas, jornada_pessoas).
-- Aqui o servidor só passa a devolver a SUGESTÃO de perfil de cada pessoa, para a tela pré-preencher:
--   lider    = marcado como líder no cadastro e sem marcação de ponto nos últimos 30 dias
--   aprendiz = cargo de aprendiz · estagio = cargo de estagiário
-- Função interna (sem grant): só é chamada de dentro das funções da elaboração, que já conferem o acesso.

create or replace function tata_plus.escala_elab_sugere__int(p_matricula text, p_lider boolean, p_cargo text)
returns text language sql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $$
  select case
    when p_cargo ilike '%aprendiz%' then 'aprendiz'
    when p_cargo ilike '%estagi%' then 'estagio'
    when p_lider is true and not exists (
      select 1 from dp_rh.ponto_dia d
      where d.matricula = p_matricula and d.data > current_date - 30 and coalesce(d.qtd_marcacoes, 0) > 0) then 'lider'
  end
$$;
revoke all on function tata_plus.escala_elab_sugere__int(text, boolean, text) from public, anon, authenticated;

create or replace function tata_plus.escala_elab_depto_pessoas(p_unidade text, p_departamento text)
returns jsonb language plpgsql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
begin
  if not (tata_plus.gov_tenho_alguma('governanca-app-escala')
          and tata_plus.pode_botao('governanca-app-escala::elaborar-escala')
          and tata_plus.escala_sou_admin()) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('matricula', p.matricula, 'nome', p.nome,
             'sugere', tata_plus.escala_elab_sugere__int(p.matricula, p.lider, p.cargo))) order by p.nome)
    from tata_plus.profiles p
    where p.status = 'Ativo' and p.unidade = p_unidade and p.departamento = p_departamento), '[]'::jsonb);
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
    'params', r.params, 'pode_editar', v_adm,
    'pessoas', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('matricula', p.matricula, 'nome', p.nome,
               'equipe', rp.equipe, 'subequipe', rp.subequipe,
               'sugere', tata_plus.escala_elab_sugere__int(p.matricula, p.lider, p.cargo))) order by p.nome)
      from tata_plus.profiles p
      left join dp_rh.escala_regra_pessoa rp on rp.regra_id = r.id and rp.matricula = p.matricula
      where p.status = 'Ativo' and p.unidade = r.unidade and p.departamento = r.departamento
        and (v_adm or exists (select 1 from tata_plus.escala_meu_time() t where t.matricula = p.matricula))), '[]'::jsonb));
end $function$;

create or replace function tata_plus.escala_elab_contexto(p_regra_id bigint, p_inicio date, p_fim date)
returns jsonb language plpgsql stable security definer set search_path to 'tata_plus', 'dp_rh', 'public' as $function$
declare r dp_rh.escala_regra; v_adm boolean := tata_plus.escala_sou_admin(); v_pes jsonb;
begin
  if not tata_plus.escala_elab_pode(p_regra_id) then
    raise exception 'sem acesso a esta ação' using errcode = '42501';
  end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio or p_fim - p_inicio > 34 then
    raise exception 'O período da escala vai de 1 a 35 dias.';
  end if;
  select * into r from dp_rh.escala_regra where id = p_regra_id;

  select coalesce(jsonb_agg(x.j order by x.nome), '[]'::jsonb) into v_pes
  from (
    select p.nome,
      jsonb_strip_nulls(jsonb_build_object(
        'matricula', p.matricula, 'nome', p.nome, 'cargo', p.cargo,
        'sugere', tata_plus.escala_elab_sugere__int(p.matricula, p.lider, p.cargo),
        'equipe', rp.equipe, 'subequipe', rp.subequipe,
        'admissao', case when p.data_admissao > p_inicio then to_char(p.data_admissao, 'YYYY-MM-DD') end,
        'demissao', (select to_char(min(d), 'YYYY-MM-DD') from (
                       select p.data_demissao d
                       union all select dm.data_demissao from dp_rh.demissoes dm where dm.matricula = p.matricula
                     ) z where d between p_inicio - 1 and p_fim),
        'ferias', (select jsonb_agg(jsonb_build_array(to_char(v.i, 'YYYY-MM-DD'), to_char(v.f, 'YYYY-MM-DD')))
                   from dp_rh.ferias fe
                   cross join lateral (values (fe.ini1, fe.fim1), (fe.ini2, fe.fim2), (fe.ini3, fe.fim3)) v(i, f)
                   where fe.matricula = p.matricula and fe.aprovado = 'Sim'
                     and v.i is not null and v.f is not null and v.i <= p_fim and v.f >= p_inicio),
        'comp_feriado', (select count(*) from dp_rh.feriados_horas fh
                         where fh.matricula = p.matricula and fh.decisao = 'Folga' and fh.data_folga is null),
        'comp_datas', (select jsonb_agg(to_char(fh.data_folga, 'YYYY-MM-DD') order by fh.data_folga)
                       from dp_rh.feriados_horas fh
                       where fh.matricula = p.matricula and fh.decisao = 'Folga'
                         and fh.data_folga between p_inicio and p_fim),
        'aniv_folga', (select to_char(a.dia, 'YYYY-MM-DD')
                       from generate_series(p_inicio, p_fim, interval '1 day') g(dia0)
                       cross join lateral (select g.dia0::date dia) a
                       where p.data_nascimento is not null
                         and extract(month from a.dia) = extract(month from p.data_nascimento)
                         and extract(day from a.dia) = extract(day from p.data_nascimento)
                         and coalesce((tata_plus.escala_folga_aniversario_de__int(p.matricula, a.dia) ->> 'elegivel')::boolean, false)
                       limit 1)
      )) j
    from tata_plus.profiles p
    left join dp_rh.escala_regra_pessoa rp on rp.regra_id = r.id and rp.matricula = p.matricula
    where p.status = 'Ativo' and p.unidade = r.unidade and p.departamento = r.departamento
      and (v_adm or exists (select 1 from tata_plus.escala_meu_time() t where t.matricula = p.matricula))
  ) x;

  return jsonb_build_object(
    'regra', jsonb_build_object('id', r.id, 'nome', r.nome, 'unidade', r.unidade, 'departamento', r.departamento, 'params', r.params),
    'inicio', to_char(p_inicio, 'YYYY-MM-DD'), 'fim', to_char(p_fim, 'YYYY-MM-DD'),
    'pessoas', v_pes,
    'feriados', tata_plus.escala_feriados_periodo__int(p_inicio, p_fim));
end $function$;
