# -*- coding: utf-8 -*-
"""
resnet32_layout.py - definisi bersama (tabel layer, format bilangan, tata letak
ROM) yang HARUS sama dengan rtl/resnet32_pkg.vhd. Dipakai oleh export_params.py,
golden_model.py, dan train_resnet32.py.
"""

RELU_EACH_BLOCK = False     # sama dengan konstanta RELU_EACH_BLOCK di resnet32_pkg.vhd

ACT_W, ACT_FRAC = 16, 8     # aktivasi Q7.8
WGT_W, WGT_FRAC = 8, 6      # bobot Q1.6
RECIP_SHIFT = 24
NORM_SHIFT = 16
PROB_W = 17
NUM_CLASSES = 10
POOL_CH = 64
FC_W_BASE = 460944
FC_P_BASE = 1136
W_DEPTH = FC_W_BASE + NUM_CLASSES * POOL_CH
P_DEPTH = FC_P_BASE + NUM_CLASSES


def layer_table(relu_each_block: bool = RELU_EACH_BLOCK):
    """31 layer konvolusi, sama persis dengan build_layer_table di VHDL."""
    t = [dict(kind="stem", cin=1, cout=16, idl=5, odl=5, s2=False, bn=False,
              relu_add=False, sc_ch=0, sc_dl=0, sc_down=False, w=0, p=0)]
    w, p = 9 * 1 * 16, 16
    for s in range(3):
        ch, dl = 16 << s, 5 - s
        for j in range(5):
            down = s > 0 and j == 0
            cin, idl = (ch // 2, dl + 1) if down else (ch, dl)
            t.append(dict(kind="conv1", cin=cin, cout=ch, idl=idl, odl=dl, s2=down, bn=True,
                          relu_add=False, sc_ch=0, sc_dl=0, sc_down=False, w=w, p=p))
            w += 9 * cin * ch
            p += ch
            t.append(dict(kind="conv2", cin=ch, cout=ch, idl=dl, odl=dl, s2=False, bn=True,
                          relu_add=relu_each_block or j == 4, sc_ch=cin, sc_dl=idl,
                          sc_down=down, w=w, p=p))
            w += 9 * ch * ch
            p += ch
    assert w == FC_W_BASE and p == FC_P_BASE, (w, p)
    return t
