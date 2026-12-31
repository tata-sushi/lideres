-- Feriados › inserir feriado trabalhado à mão (líderes sem marcação de ponto).
-- A linha manual fica na mesma tabela dp_rh.feriados_horas, com origem = 'manual', quem inseriu e quando.
-- A sincronização do RHiD (public.feriado_sync) deixa de trocar os dados de uma linha manual.
-- Nada é apagado e nenhuma linha do RHiD muda por aqui. Botão governanca-kpis-rh-feriados::inserir-feriado.

-- ───────────────────────── Colunas de registro ─────────────────────────
alter table dp_rh.feriados_horas
  add column if not exists criado_por     text,
  add column if not exists atualizado_em  timestamptz,
  add column if not exists atualizado_por text;

create or replace trigger carimbar_atualizacao
  before insert or update on dp_rh.feriados_horas
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao
  after insert or update or delete on dp_rh.feriados_horas
  for each row execute function registro.registrar_movimentacao('id');

-- ───────────────────────── Sincronização: não mexe na linha manual ─────────────────────────
create or replace function public.feriado_sync(p_rows jsonb)
 returns integer
 language plpgsql
 security definer
 set search_path to 'dp_rh', 'public'
as $function$
declare v_n int := 0;
begin
  insert into dp_rh.feriados_horas
    (matricula, colaborador, unidade, departamento, data_feriado, feriado_nome, horas, saldo_anterior,
     decisao, decisao_por, origem)
  select nullif(trim(r->>'matricula'),''), r->>'colaborador', r->>'unidade', r->>'departamento',
         (r->>'data_feriado')::date, r->>'feriado_nome', r->>'horas', r->>'saldo_anterior',
         case when left(coalesce(r->>'saldo_anterior',''),1)='-' then 'Não tem direito' else null end,
         case when left(coalesce(r->>'saldo_anterior',''),1)='-' then 'auto' else null end,
         'rhid'
  from jsonb_array_elements(p_rows) r
  where coalesce(trim(r->>'matricula'),'') <> '' and coalesce(r->>'data_feriado','') <> ''
  on conflict (matricula, data_feriado) do update set
    colaborador   = excluded.colaborador,
    unidade       = excluded.unidade,
    departamento  = excluded.departamento,
    feriado_nome  = excluded.feriado_nome,
    horas         = excluded.horas,
    saldo_anterior= excluded.saldo_anterior,
    updated_at    = now()
  where dp_rh.feriados_horas.origem <> 'manual';            -- linha inserida à mão: o RHiD não troca
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

-- ───────────────────────── Leitura: quais linhas são manuais ─────────────────────────
-- Complementa tata_plus.feriado_listar (sem mudar a assinatura dela). Mesma porta e mesmo corte de linha.
create or replace function tata_plus.feriado_manuais()
returns table (matricula text, data_feriado date, criado_por text, criado_em timestamptz)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare v_todas boolean := true; v_sub text[];
begin
  if not tata_plus.gov_tenho_alguma('governanca-kpis-rh-feriados') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  if not tata_plus.eh_servico() then v_todas := tata_plus.ve_todas_linhas(); end if;
  if not v_todas then v_sub := tata_plus.minha_subarvore(); end if;
  return query
  select f.matricula, f.data_feriado, f.criado_por, f.created_at
    from dp_rh.feriados_horas f
   where f.origem = 'manual' and (v_todas or f.matricula = any(v_sub));
end $$;
revoke all on function tata_plus.feriado_manuais() from public, anon;
grant execute on function tata_plus.feriado_manuais() to authenticated;

-- ───────────────────────── Gravação: inserir ou corrigir uma linha manual ─────────────────────────
-- p_editar = false: insere; se a pessoa já tem linha naquele feriado (manual ou RHiD), avisa e não grava.
-- p_editar = true : corrige a linha manual; linha do RHiD nunca muda por aqui.
-- p_horas no formato das outras linhas: "7h33m" ou "8h". p_decisao: nula (pendente), Pagamento, Folga ou Não tem direito.
create or replace function tata_plus.feriado_manual_salvar(
  p_matricula text, p_data_feriado date, p_feriado_nome text, p_horas text,
  p_decisao text default null, p_data_folga date default null, p_editar boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt    text := tata_plus.minha_matricula();
  v_nome  text := tata_plus.meu_nome();
  v_mat   text := btrim(coalesce(p_matricula, ''));
  v_hor   text := lower(replace(btrim(coalesce(p_horas, '')), ' ', ''));
  v_dec   text := nullif(btrim(coalesce(p_decisao, '')), '');
  v_p     record;
  v_linha record;
begin
  if v_mt is null then
    return jsonb_build_object('ok', false, 'erro', 'sem login');
  end if;
  if not tata_plus.pode_botao('governanca-kpis-rh-feriados::inserir-feriado') then
    return jsonb_build_object('ok', false, 'erro', 'sem permissão para inserir feriado');
  end if;
  if v_mat = '' or p_data_feriado is null then
    return jsonb_build_object('ok', false, 'erro', 'Informe o colaborador e a data do feriado.');
  end if;
  if v_hor !~ '^\d{1,2}h(\d{2}m)?$' or v_hor ~ 'h([6-9]\d)m' then
    return jsonb_build_object('ok', false, 'erro', 'Horas no formato 7h33m.');
  end if;
  if v_dec is not null and v_dec not in ('Pagamento', 'Folga', 'Não tem direito') then
    return jsonb_build_object('ok', false, 'erro', 'Decisão inválida.');
  end if;
  if v_dec = 'Folga' and p_data_folga is null then
    return jsonb_build_object('ok', false, 'erro', 'Informe a data da folga.');
  end if;

  select p.nome, p.unidade, p.departamento into v_p
    from tata_plus.profiles p where p.matricula::text = v_mat;
  if not found then
    return jsonb_build_object('ok', false, 'erro', 'Colaborador não encontrado.');
  end if;

  select f.id, f.origem into v_linha
    from dp_rh.feriados_horas f where f.matricula = v_mat and f.data_feriado = p_data_feriado
    for update;

  if not p_editar then
    if found then
      return jsonb_build_object('ok', false, 'erro',
        'Este colaborador já tem linha neste feriado' || case when v_linha.origem = 'manual' then ' (inserida à mão): use o lápis para corrigir.' else ' (vinda do RHiD).' end);
    end if;
    insert into dp_rh.feriados_horas
      (matricula, colaborador, unidade, departamento, data_feriado, feriado_nome, horas,
       decisao, decisao_por, decisao_em, data_folga, origem, criado_por)
    values
      (v_mat, v_p.nome, v_p.unidade, v_p.departamento, p_data_feriado, nullif(btrim(coalesce(p_feriado_nome, '')), ''), v_hor,
       v_dec, case when v_dec is not null then coalesce(v_nome, v_mt) end, case when v_dec is not null then now() end,
       case when v_dec = 'Folga' then p_data_folga end, 'manual', coalesce(v_nome, v_mt));
    return jsonb_build_object('ok', true, 'acao', 'inserido');
  end if;

  if not found then
    return jsonb_build_object('ok', false, 'erro', 'Linha não encontrada.');
  end if;
  if v_linha.origem <> 'manual' then
    return jsonb_build_object('ok', false, 'erro', 'Só linhas inseridas à mão podem ser corrigidas aqui.');
  end if;
  update dp_rh.feriados_horas set
    feriado_nome = coalesce(nullif(btrim(coalesce(p_feriado_nome, '')), ''), feriado_nome),
    horas        = v_hor,
    decisao      = v_dec,
    decisao_por  = case when v_dec is not null then coalesce(v_nome, v_mt) end,
    decisao_em   = case when v_dec is not null then now() end,
    data_folga   = case when v_dec = 'Folga' then p_data_folga end,
    updated_at   = now()
  where id = v_linha.id;
  return jsonb_build_object('ok', true, 'acao', 'corrigido');
end $$;
revoke all on function tata_plus.feriado_manual_salvar(text, date, text, text, text, date, boolean) from public, anon;
grant execute on function tata_plus.feriado_manual_salvar(text, date, text, text, text, date, boolean) to authenticated;

-- ───────────────────────── Catálogo ─────────────────────────
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo) values
  ('governanca-kpis-rh-feriados::inserir-feriado', 'governanca-kpis-rh-feriados', 'Inserir feriado trabalhado', 'botao', 20, true)
on conflict (aba_id) do nothing;
