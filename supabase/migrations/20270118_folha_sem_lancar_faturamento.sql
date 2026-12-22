-- Folha de Pagamento: o botão "Lançar faturamento" saiu da aba Faturamento (pedido do usuário).
delete from tata_plus.governanca_abas_liberacoes where aba_id = 'governanca-kpis-rh-folha::lancar-faturamento';
delete from tata_plus.governanca_abas where aba_id = 'governanca-kpis-rh-folha::lancar-faturamento';
