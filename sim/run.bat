iverilog -o run.vvp -g2012 ..\tb\tb.v ..\rtl\m_arb_rr.v ..\rtl\m_assert.v ..\rtl\m_ff.v ..\rtl\m_onehot2bin.v ..\rtl\m_sr_ff.v ..\rtl\m_mux_one_hot.v ..\rtl\m_first_set.v
vvp run.vvp
