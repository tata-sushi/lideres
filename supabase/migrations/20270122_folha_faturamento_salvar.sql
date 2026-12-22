-- Folha de Pagamento, aba Faturamento: gravação do Lançar Faturamento.
-- Porta única: confere o botão (que já confere a página) e o Valor 'folha'. Grava só os campos recebidos, para não desfazer
-- o que outra pessoa mudou. Mês fechado, autor e histórico ficam com os gatilhos da tabela.
create or replace function tata_plus.folha_faturamento_salvar(p_competencia text, p_unidade text, p_dados jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_campos constant text[] := array['bruto', 'liquido', 'salao', 'servico', 'repique', 'retencao', 'pedidos'];
  v_k text;
  f   fechamento_folha.faturamento_mes%rowtype;
begin
  if not tata_plus.pode_botao('governanca-kpis-rh-folha::lancar-faturamento') then
    raise exception 'Você não tem permissão para lançar o faturamento.' using errcode = '42501';
  end if;
  if not tata_plus.pode_ver_valores('folha') then       -- sem ver os valores, gravaria às cegas
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if p_unidade is null or p_unidade not in ('Itaim', 'Pinheiros', 'Poke - Pinheiros') then
    raise exception 'Unidade inválida.';
  end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' or p_dados = '{}'::jsonb then
    raise exception 'Nenhum campo para gravar.';
  end if;
  for v_k in select jsonb_object_keys(p_dados) loop
    if not v_k = any(v_campos) then raise exception 'Campo inválido: %.', v_k; end if;
    if p_unidade = 'Poke - Pinheiros' and v_k in ('salao', 'servico', 'repique', 'retencao') then
      raise exception 'O Poke não tem salão, serviço, repique nem retenção.';
    end if;
  end loop;
  if not fechamento_folha.competencia_aberta(p_competencia) then
    raise exception 'O mês está fechado ou não existe.';
  end if;
  -- serviço, repique e retenção mudam a gorjeta: não mudam com a etapa concluída
  if p_dados ?| array['servico', 'repique', 'retencao'] and exists (
       select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'gorjeta' and e.concluida) then
    raise exception 'A etapa Gorjeta deste mês está concluída. Reabra para mudar serviço, repique ou retenção.';
  end if;

  insert into fechamento_folha.faturamento_mes as t (competencia, unidade, bruto, liquido, salao, servico, repique, retencao_pct, pedidos)
  values (p_competencia, p_unidade, (p_dados->>'bruto')::numeric, (p_dados->>'liquido')::numeric, (p_dados->>'salao')::numeric, (p_dados->>'servico')::numeric,
          (p_dados->>'repique')::numeric, (p_dados->>'retencao')::numeric, (p_dados->>'pedidos')::integer)
  on conflict (competencia, unidade) do update set
    bruto        = case when p_dados ? 'bruto'    then excluded.bruto        else t.bruto end,
    liquido      = case when p_dados ? 'liquido'  then excluded.liquido      else t.liquido end,
    salao        = case when p_dados ? 'salao'    then excluded.salao        else t.salao end,
    servico      = case when p_dados ? 'servico'  then excluded.servico      else t.servico end,
    repique      = case when p_dados ? 'repique'  then excluded.repique      else t.repique end,
    retencao_pct = case when p_dados ? 'retencao' then excluded.retencao_pct else t.retencao_pct end,
    pedidos      = case when p_dados ? 'pedidos'  then excluded.pedidos      else t.pedidos end
  returning * into f;
  if f.liquido > f.bruto then raise exception 'O líquido não pode ser maior que o bruto.'; end if;
  if f.salao > f.liquido then raise exception 'O líquido do salão não pode ser maior que o líquido total.'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function tata_plus.folha_faturamento_salvar(text, text, jsonb) from public, anon;
grant execute on function tata_plus.folha_faturamento_salvar(text, text, jsonb) to authenticated;

-- Leitura: passa a devolver também o serviço do mês como foi digitado (servMes), para o formulário não confundir com a soma dos dias.
create or replace function tata_plus.folha_faturamento()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_valor boolean := tata_plus.pode_ver_valores('folha');
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    've_valores', v_valor,
    'meses', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim, 'fechada', c.fechada) order by c.competencia), '[]'::jsonb)
                from fechamento_folha.competencias c),
    'numeros', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'competencia', x.competencia, 'unidade', x.unidade, 'pedidos', x.pedidos, 'retencao', x.retencao_pct,
               'pct', round(x.serv / nullif(x.salao, 0) * 100, 2),
               'bruto',    case when v_valor then x.bruto end,
               'liquido',  case when v_valor then x.liquido end,
               'salao',    case when v_valor then x.salao end,
               'servico',  case when v_valor then x.serv end,
               'servMes',  case when v_valor then x.servico end,
               'repique',  case when v_valor then x.repique end,
               'servRep',  case when v_valor then x.serv + coalesce(x.repique, 0) end,
               'total',    case when v_valor then round((x.serv + coalesce(x.repique, 0)) * (1 - x.retencao_pct / 100), 2) end)
             order by x.competencia, x.unidade), '[]'::jsonb)
        from (select f.*,
                     -- serviço do mês informado; se não houver, a soma dos dias lançados na Gorjeta
                     coalesce(f.servico, (select sum(g.valor) from fechamento_folha.gorjeta_dia g
                                           where g.unidade = f.unidade and g.data between c.inicio and c.fim)) as serv
                from fechamento_folha.faturamento_mes f
                join fechamento_folha.competencias c using (competencia)) x));
end $$;
revoke all on function tata_plus.folha_faturamento() from public, anon;
grant execute on function tata_plus.folha_faturamento() to authenticated;
