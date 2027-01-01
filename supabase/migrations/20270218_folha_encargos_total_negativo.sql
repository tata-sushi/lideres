-- Folha de Pagamento, Gorjeta: o total dos encargos antigos passa a aceitar valor negativo.
-- É a foto da planilha: em algumas linhas a contribuição sindical passa da gorjeta com os encargos. Os outros campos continuam sem negativo.
alter table fechamento_folha.gorjeta_encargos_historico
  drop constraint gorjeta_encargos_historico_valores,
  add constraint gorjeta_encargos_historico_valores check (coalesce(least(decimo_terceiro, ferias, fgts, inss, contribuicao_sindical) >= 0, true));

-- Um ensaio com valores inventados, desfeito no fim: o total negativo entra, os outros não.
do $ensaio$
declare v_erro text; v_c text; p record;
begin
  select r.competencia, r.matricula, r.unidade into p from fechamento_folha.resultado_mes r
   where r.competencia < '2024-01' and not exists (select 1 from fechamento_folha.gorjeta_encargos_historico h where h.competencia = r.competencia and h.matricula = r.matricula and h.unidade = r.unidade) order by r.competencia, r.matricula limit 1;
  if found then
    begin
      foreach v_c in array array['decimo_terceiro', 'ferias', 'fgts', 'inss', 'contribuicao_sindical'] loop
        begin
          execute format('insert into fechamento_folha.gorjeta_encargos_historico (competencia, matricula, unidade, %I) values ($1, $2, $3, -0.01)', v_c) using p.competencia, p.matricula, p.unidade;
          v_erro := 'aceitou negativo em ' || v_c;
        exception when check_violation then null;
        end;
      end loop;
      if v_erro is null then insert into fechamento_folha.gorjeta_encargos_historico (competencia, matricula, unidade, contribuicao_sindical, total) values (p.competencia, p.matricula, p.unidade, 13, -10.74); end if;
      raise exception using errcode = 'ENSA1', message = 'desfaz';
    exception when sqlstate 'ENSA1' then null;
              when check_violation then v_erro := 'o total negativo continua recusado';
    end;
  end if;
  if v_erro is not null then raise exception 'O ensaio não saiu como devia: %. Nada foi aplicado.', v_erro; end if;
end $ensaio$;
