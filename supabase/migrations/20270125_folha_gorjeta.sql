-- Folha de Pagamento, aba Gorjeta: leitura do mês e gravação do serviço de cada dia.
-- Conta do dia: valor × (1 − retenção) ÷ soma dos pontos de quem estava na divisão. O total da pessoa é o pago (resultado_mes).

-- Mês importado da planilha já foi pago: o dia não muda pela página.
create or replace function fechamento_folha.gorjeta_lancavel(p_competencia text)
returns boolean
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select exists (select 1 from fechamento_folha.competencias c where c.competencia = p_competencia and not c.fechada)
     and not exists (select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'gorjeta' and e.concluida)
     and not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = p_competencia and r.origem = 'importado');
$$;
revoke all on function fechamento_folha.gorjeta_lancavel(text) from public, anon, authenticated;

-- Leitura. Sem mês informado, abre no último com a gorjeta das pessoas.
create or replace function tata_plus.folha_gorjeta(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_mt    text    := tata_plus.minha_matricula();
  v_todas boolean := dp_rh.ferias_eh_rh(v_mt);          -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub   text[]  := tata_plus.minha_subarvore();
  v_valor boolean := tata_plus.pode_ver_valores('folha');
  c       fechamento_folha.competencias%rowtype;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k
   where k.competencia = coalesce(p_competencia, (select max(r.competencia) from fechamento_folha.resultado_mes r), (select max(m.competencia) from fechamento_folha.competencias m));
  if not found then raise exception 'Mês não encontrado.'; end if;
  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia) from fechamento_folha.competencias k),
    -- dias que a página pode lançar ou corrigir
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim) order by k.competencia), '[]'::jsonb)
                    from fechamento_folha.competencias k where fechamento_folha.gorjeta_lancavel(k.competencia)),
    'lancados', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end) order by g.data), '[]'::jsonb)
                   from fechamento_folha.gorjeta_dia g join fechamento_folha.competencias k on g.data between k.inicio and k.fim
                  where fechamento_folha.gorjeta_lancavel(k.competencia)),
    -- até fevereiro/2025 o valor do dia já inclui o repique
    'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'retencao', f.retencao_pct,
                          'repique', case when v_valor then case when c.competencia > '2025-02' then coalesce(f.repique, 0) else 0 end end)), '[]'::jsonb)
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end,
                      'pontos', (select coalesce(sum(coalesce(p.pontos, r.ponto_gorjeta)), 0)
                                   from fechamento_folha.resultado_mes r
                                   left join fechamento_folha.presenca_dia p on p.data = g.data and p.matricula = r.matricula and p.unidade = r.unidade
                                  where r.competencia = c.competencia and r.unidade = g.unidade)) order by g.data), '[]'::jsonb)
               from fechamento_folha.gorjeta_dia g where g.data between c.inicio and c.fim),
    'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', r.matricula, 'nome', r.nome, 'unidade', r.unidade, 'departamento', r.departamento, 'cargo', r.cargo,
                         'pontos', r.ponto_gorjeta, 'gorjeta', case when v_valor then r.gorjeta end, 'admissao', r.admissao, 'demissao', r.demissao)), '[]'::jsonb)
                  from fechamento_folha.resultado_mes r where r.competencia = c.competencia and (v_todas or r.matricula = any(v_sub))),
    'excecoes', (select coalesce(jsonb_agg(jsonb_build_object('matricula', p.matricula, 'unidade', p.unidade, 'data', p.data, 'codigo', p.codigo, 'pontos', p.pontos)), '[]'::jsonb)
                   from fechamento_folha.presenca_dia p where p.data between c.inicio and c.fim and (v_todas or p.matricula = any(v_sub))));
end $$;
revoke all on function tata_plus.folha_gorjeta(text) from public, anon;
grant execute on function tata_plus.folha_gorjeta(text) to authenticated;

-- Lançar ou corrigir o serviço de um dia.
create or replace function tata_plus.folha_gorjeta_salvar(p_unidade text, p_data date, p_valor numeric)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
begin
  if not tata_plus.pode_botao('governanca-kpis-rh-folha::nova-gorjeta') then
    raise exception 'Você não tem permissão para lançar a gorjeta.' using errcode = '42501';
  end if;
  if not tata_plus.pode_ver_valores('folha') then
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if p_unidade is null or p_unidade not in ('Itaim', 'Pinheiros') then raise exception 'Só Itaim e Pinheiros repartem gorjeta.'; end if;
  if p_valor is null or not p_valor > 0 then raise exception 'Informe o valor.'; end if;
  if p_data is null or p_data > (now() at time zone 'America/Sao_Paulo')::date then raise exception 'Use uma data até hoje.'; end if;
  if not fechamento_folha.gorjeta_lancavel(fechamento_folha.mes_do_dia(p_data)) then
    raise exception 'Este dia é de um mês já pago, fechado ou com a etapa Gorjeta concluída.';
  end if;
  insert into fechamento_folha.gorjeta_dia as g (data, unidade, valor) values (p_data, p_unidade, round(p_valor, 2))
  on conflict (data, unidade) do update set valor = excluded.valor;
  return jsonb_build_object('ok', true, 'competencia', fechamento_folha.mes_do_dia(p_data));
end $$;
revoke all on function tata_plus.folha_gorjeta_salvar(text, date, numeric) from public, anon;
grant execute on function tata_plus.folha_gorjeta_salvar(text, date, numeric) to authenticated;

-- Excluir um dia lançado por engano.
create or replace function tata_plus.folha_gorjeta_excluir(p_unidade text, p_data date)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
begin
  if not tata_plus.pode_botao('governanca-kpis-rh-folha::excluir-gorjeta') then
    raise exception 'Você não tem permissão para excluir a gorjeta.' using errcode = '42501';
  end if;
  if not coalesce(fechamento_folha.gorjeta_lancavel(fechamento_folha.mes_do_dia(p_data)), false) then
    raise exception 'Este dia é de um mês já pago, fechado ou com a etapa Gorjeta concluída.';
  end if;
  delete from fechamento_folha.gorjeta_dia where data = p_data and unidade = p_unidade;
  if not found then raise exception 'Este dia não está lançado.'; end if;
  return jsonb_build_object('ok', true, 'competencia', fechamento_folha.mes_do_dia(p_data));
end $$;
revoke all on function tata_plus.folha_gorjeta_excluir(text, date) from public, anon;
grant execute on function tata_plus.folha_gorjeta_excluir(text, date) to authenticated;