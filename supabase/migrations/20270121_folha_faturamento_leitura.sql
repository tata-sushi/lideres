-- Folha de Pagamento, aba Faturamento: leitura dos meses e dos números de cada unidade.
-- Porta única: confere a página e só devolve R$ a quem tem o Valor 'folha' (admin sempre). Não grava nada.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo)
values ('folha', 'governanca-kpis-rh-folha', 'Folha de Pagamento: valores (R$)', 'valor', 90, true)
on conflict (aba_id) do nothing;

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
