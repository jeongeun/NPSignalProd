#!/usr/bin/env python3
# ============================================================================
# plot_quicklook.py
#
# Quick, no-event-selection sanity plots (leading electron pT, PuppiMET pT,
# electron-MET transverse mass) for one sample's NanoAODSIM output files.
# Every Electron in every event is used for the electron pT plot; the MET
# and mT plots use one entry per event (leading electron only, events with
# zero electrons skipped for mT).
#
# Usage:
#   conda activate root6
#   python3 plot_quicklook.py <sample_dir> [-o outfile.png]
#
# Example:
#   python3 plot_quicklook.py \
#     ../../outputs/2022preEE/WprimeToENu_M-6400_kR-5p0_LO_NNPDF31nnlo
# ============================================================================
import argparse
import glob
import os
import sys

import ROOT

ROOT.gROOT.SetBatch(True)
ROOT.gStyle.SetOptStat(1111)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("sample_dir", help="directory containing the sample's *.root NanoAODSIM files")
    ap.add_argument("-o", "--outfile", default="quicklook.png", help="output PNG path")
    args = ap.parse_args()

    files = sorted(glob.glob(os.path.join(args.sample_dir, "*.root")))
    if not files:
        sys.exit(f"no *.root files found under {args.sample_dir}")
    print(f"found {len(files)} files")

    df = ROOT.RDataFrame("Events", files)
    print(f"total events: {df.Count().GetValue()}")

    # leading electron pt (skip events with no electrons)
    df_e = df.Filter("nElectron > 0").Define("lead_ele_pt", "Electron_pt[0]")

    # transverse mass from leading electron + PuppiMET
    df_mt = df_e.Define(
        "mT",
        "sqrt(2.0 * Electron_pt[0] * PuppiMET_pt * "
        "(1.0 - cos(Electron_phi[0] - PuppiMET_phi)))",
    )

    h_ele_pt = df_e.Histo1D(("h_ele_pt", "Leading electron p_{T};p_{T} [GeV];Events", 100, 0, 4000), "lead_ele_pt")
    h_met_pt = df.Histo1D(("h_met_pt", "PuppiMET p_{T};p_{T} [GeV];Events", 100, 0, 4000), "PuppiMET_pt")
    h_mt = df_mt.Histo1D(("h_mt", "m_{T}(e, PuppiMET);m_{T} [GeV];Events", 100, 0, 8000), "mT")

    canvas = ROOT.TCanvas("c", "c", 1500, 500)
    canvas.Divide(3, 1)

    for i, h in enumerate((h_ele_pt, h_met_pt, h_mt), start=1):
        canvas.cd(i)
        ROOT.gPad.SetLogy(True)
        h.SetLineWidth(2)
        h.Draw("hist")

    canvas.SaveAs(args.outfile)
    print(f"wrote {args.outfile}")


if __name__ == "__main__":
    main()
