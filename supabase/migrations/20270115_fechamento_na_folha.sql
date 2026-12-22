-- Fechamento da Folha passa a viver dentro de Folha de Pagamento (compliance/kpis/rh/folha.html).
-- As abas e os botões mudam de página (ninguém tinha liberação neles); a página antiga sai do catálogo.
update tata_plus.governanca_abas
   set aba_id = replace(aba_id, 'governanca-kpis-rh-fechamento::', 'governanca-kpis-rh-folha::'),
       pagina_id = 'governanca-kpis-rh-folha', ordem = ordem + 1
 where pagina_id = 'governanca-kpis-rh-fechamento'
   and aba_id not in ('governanca-kpis-rh-fechamento::sobre', 'governanca-kpis-rh-fechamento::dashboard');

update tata_plus.governanca_abas set label = 'KPIs', ordem = 7 where aba_id = 'governanca-kpis-rh-folha::dashboard';
update tata_plus.governanca_abas set ordem = 17 where aba_id = 'governanca-kpis-rh-folha::enviar-holerites';

delete from tata_plus.governanca_abas where pagina_id = 'governanca-kpis-rh-fechamento';
delete from tata_plus.governanca_paginas where pagina_id = 'governanca-kpis-rh-fechamento';
