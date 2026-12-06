"""Liquid Analyzer Acoustic Compiler (LAAC) v0.1 - transparent, bounded reference implementation.
Pipeline: property record -> normalize -> IR -> predicted features -> empirical correction -> signature -> recognition.
Seed property values in SEED_RECORDS are PLACEHOLDERS (citation_required): replace with traceable sources in P0.
"""
import json, math, sys, hashlib
from dataclasses import dataclass, field, asdict
from typing import Optional, Dict, List

STATUSES = ["EMPIRICALLY TRAINED","PHYSICS-SEEDED","CALIBRATED","VALIDATED FOR TEST SCOPE","RESEARCH ONLY"]
REQUIRED = ["material_id","name","kind","composition","density","sound_speed","viscosity","temperature","phase","citation"]

# ---------- Module A: ingestor ----------
@dataclass
class PropertyRecord:
    material_id:str; name:str; kind:str          # kind: pure|mixture|commercial|variable|unknown
    composition:str; density:Optional[float]=None; density_unit:str="kg/m3"
    sound_speed:Optional[float]=None; sound_speed_unit:str="m/s"
    viscosity:Optional[float]=None; viscosity_unit:str="Pa.s"
    temperature:Optional[float]=None; temperature_unit:str="C"
    phase:str="liquid"; citation:str=""; method:str=""; pressure_kpa:Optional[float]=None
    attenuation_db_per_m:Optional[float]=None; uncertainty:Dict[str,float]=field(default_factory=dict)
    verified:bool=False

def ingest(raw:dict)->PropertyRecord:
    rec = PropertyRecord(**raw)
    missing=[k for k in REQUIRED if getattr(rec,k) in (None,"")]
    if missing: raise ValueError(f"{rec.material_id or '?'}: missing required fields {missing} (no fabrication)")
    if rec.kind not in ("pure","mixture","commercial","variable","unknown"): raise ValueError("bad kind")
    if rec.phase!="liquid": raise ValueError("phase must be confirmed liquid")
    return rec

# ---------- Module B: normalizer ----------
_VISC={"Pa.s":1.0,"mPa.s":1e-3,"cP":1e-3,"P":0.1}
def normalize(r:PropertyRecord)->dict:
    T=r.temperature
    TC = T if r.temperature_unit=="C" else (T-273.15 if r.temperature_unit=="K" else (T-32)*5/9)
    if r.viscosity_unit=="mm2/s": mu = r.viscosity*1e-6*r.density   # kinematic cSt -> dynamic
    else: mu = r.viscosity*_VISC[r.viscosity_unit]
    c = r.sound_speed*(0.3048 if r.sound_speed_unit=="ft/s" else 1.0)
    d = r.density*(1000 if r.density_unit=="g/cm3" else 1.0)
    return dict(id=r.material_id,name=r.name,kind=r.kind,T_C=TC,T_K=TC+273.15,rho=d,c=c,mu=mu,
                Z=d*c, attn=r.attenuation_db_per_m, unc=r.uncertainty, verified=r.verified, citation=r.citation)

# ---------- Module C: apparatus ----------
@dataclass
class Apparatus:
    profile_id:str="LA-COUPLE-01"; device:str="iPhone 14 Pro Max"; vessel:str="clear plastic"
    f_lo:float=1000.0; f_hi:float=20000.0; sample_rate:float=48000.0
    liquid_depth_m:float=0.08; vessel_diameter_m:float=0.07; wall_m:float=0.0015
    room_C:float=19.4; contact:str="connector-end dry contact"; pipeline_version:str="fe-0.1"
    vessel_Z:float=2.9e6   # approx. plastic rayl; REPLACE with measured/cited value
    air_Z:float=413.0
    def key(self): return hashlib.sha256(json.dumps(asdict(self),sort_keys=True).encode()).hexdigest()[:12]

# ---------- Module D: physics IR ----------
def R(z1,z2): return ((z2-z1)/(z2+z1))**2
def build_ir(m:dict, a:Apparatus)->dict:
    c,rho,mu,Z=m["c"],m["rho"],m["mu"],m["Z"]
    fmid=math.sqrt(a.f_lo*a.f_hi); w=2*math.pi*fmid
    alpha_visc = 2*mu*w**2/(3*rho*c**3)*4.0/3.0 if m["attn"] is None else m["attn"]/8.686  # Np/m
    L=a.liquid_depth_m
    ir=dict(
      Z=Z, wavelength_mid=c/fmid, delay_s=2*L/c,
      T_wall_liq = 1-R(a.vessel_Z,Z), R_wall_liq=R(a.vessel_Z,Z), R_air_liq=R(a.air_Z,Z),
      alpha_np_per_m=alpha_visc, loss_db_roundtrip=8.686*alpha_visc*2*L,
      f_col_1=c/(4*L), f_col_2=3*c/(4*L),
      f_half_1=c/(2*L),
      f_radial_1=c/(2*a.vessel_diameter_m),
      source="classical-viscous-only" if m["attn"] is None else "supplied-attenuation")
    rel=0.02+ (0.05 if m["kind"]!="pure" else 0)
    ir["rel_unc"]=rel
    return ir

# ---------- Module E: translator ----------
FEATURES=["f_col_1","f_radial_1","delay_s","loss_db_roundtrip","T_wall_liq","centroid_proxy"]
def translate(ir:dict, a:Apparatus)->Dict[str,dict]:
    out={}
    for f in FEATURES:
        if f=="centroid_proxy":
            v=ir["f_col_1"]*(1-0.5*min(ir["loss_db_roundtrip"],1.0)); basis="f_col_1 shifted by damping (heuristic)"; conf="LOW"
        else: v=ir[f]; basis="direct physics term"; conf="MEDIUM"
        if f=="loss_db_roundtrip" and ir["source"]=="classical-viscous-only":
            conf="LOW"
        hw=abs(v)*ir["rel_unc"]*(3 if conf=="LOW" else 1)
        out[f]=dict(pred=v,lo=v-hw,hi=v+hw,confidence=conf,basis=basis,
                    warnings=["apparatus coupling, vessel modes, temperature may dominate"])
    return out

# ---------- Module F: empirical correction ----------
class Correction:
    """per-feature additive offset learned ONLY from rows flagged split='train'. Frozen afterwards."""
    def __init__(self): self.offset={}; self.frozen=False; self.n={}
    def fit(self, rows:List[dict]):
        if self.frozen: raise RuntimeError("correction frozen")
        acc={}
        for r in rows:
            if r["split"]!="train": raise PermissionError(f"non-train row {r['material_id']} refused")
            acc.setdefault(r["feature"],[]).append(r["observed"]-r["pred"])
        for f,v in acc.items(): self.offset[f]=sum(v)/len(v); self.n[f]=len(v)
        self.frozen=True
        self.checksum=hashlib.sha256(json.dumps(self.offset,sort_keys=True).encode()).hexdigest()[:12]
    def apply(self,f,v): return v+self.offset.get(f,0.0)

# ---------- Module G: signature generator ----------
TOL_FLOOR = {
    "f_col_1": 25.0,
    "f_radial_1": 50.0,
    "delay_s": 2e-6,
    "loss_db_roundtrip": 0.5,
    "T_wall_liq": 0.01,
    "centroid_proxy": 50.0,
}

@dataclass
class Signature:
    material_id:str; name:str; kind:str; status:str; apparatus:str
    centers:Dict[str,float]; tol:Dict[str,float]; weight:Dict[str,float]; valid:Dict[str,str]
    temp_range_C:List[float]; provenance:str; metadata:dict

def make_signature(m,pred,corr:Optional[Correction],a:Apparatus,status=None,observed_sd=None):
    cen,tol,wt,val={}, {}, {}, {}
    for f,p in pred.items():
        c = corr.apply(f,p["pred"]) if corr and corr.frozen else p["pred"]
        cen[f]=c; tol[f]=max((p["hi"]-p["lo"])/2, TOL_FLOOR.get(f, 0.0))
        wt[f]=0.5 if p["confidence"]=="LOW" else 1.0
        val[f]="TENTATIVE" if p["confidence"]=="LOW" else "VALID"
        if f=="loss_db_roundtrip" and not (corr and corr.frozen):
            val[f]="INVALID"
    st = status or ("CALIBRATED" if corr and corr.frozen else "PHYSICS-SEEDED")
    if not m["verified"]: st = "RESEARCH ONLY"   # unverified source data can never be higher
    return Signature(m["id"],m["name"],m["kind"],st,a.key(),cen,tol,wt,val,[m["T_C"]-3,m["T_C"]+3],
                     "citation:"+m["citation"],dict(composition="see record",wording="closest library match"))

# ---------- Module H: recognition ----------
def recognize(obs:Dict[str,float], lib:List[Signature], a:Apparatus, noise_ok=True, accept=1.0, margin=0.25):
    if not noise_ok or not obs: return dict(outcome="INVALID MEASUREMENT",ranked=[])
    ranked=[]
    for s in lib:
        if s.apparatus!=a.key(): continue
        d=0;w=0
        for f,v in obs.items():
            if f in s.centers and s.valid[f]!="INVALID":
                z=abs(v-s.centers[f])/max(s.tol[f],1e-12); d+=s.weight[f]*z*z; w+=s.weight[f]
        if w: ranked.append((math.sqrt(d/w),s))
    ranked.sort(key=lambda t:t[0])
    if not ranked or ranked[0][0]>accept*3: return dict(outcome="UNKNOWN",ranked=[(round(d,2),s.name) for d,s in ranked])
    best=ranked[0]
    if best[0]>accept*1.5: out="UNKNOWN"
    elif len(ranked)>1 and (ranked[1][0]-best[0])<margin*max(best[0],1e-9)+margin*0.2: out="AMBIGUOUS"
    else: out="MATCH"
    return dict(outcome=out,ranked=[(round(d,2),s.name) for d,s in ranked])

# ---------- Module I: recitation ----------
def recite(res,lib):
    if res["outcome"]!="MATCH": return f"Result: {res['outcome']}. No library recitation."
    s=next(x for x in lib if x.name==res["ranked"][0][1])
    return (f"Closest research-library match under the recorded apparatus conditions: {s.name} "
            f"({s.kind}; status {s.status}). Not a direct chemical measurement; not a safety determination.")

# ---------- seed records (PLACEHOLDERS) ----------
SEED_RECORDS=[
 dict(material_id="W-DIST",name="Distilled Water",kind="pure",composition="H2O",density=998.2,sound_speed=1482.0,viscosity=1.002e-3,temperature=20,citation="CITATION REQUIRED (e.g. NIST/CRC)",verified=False),
 dict(material_id="W-TAP",name="Regular Tap Water",kind="variable",composition="H2O + dissolved minerals (local utility report needed)",density=998.0,sound_speed=1483.0,viscosity=1.0e-3,temperature=20,citation="CITATION REQUIRED",verified=False),
 dict(material_id="O-VEG",name="Vegetable/Soybean Oil",kind="mixture",composition="triglyceride mixture",density=920.0,sound_speed=1450.0,viscosity=0.06,temperature=20,citation="CITATION REQUIRED",verified=False),
 dict(material_id="G-W50",name="Glycerin-water (food grade, label conc.)",kind="mixture",composition="glycerin/water; fraction per label",density=1126.0,sound_speed=1700.0,viscosity=0.006,temperature=20,citation="CITATION REQUIRED",verified=False),
]

def build_library(corr=None,a=None):
    a=a or Apparatus(); lib=[]; preds={}
    for raw in SEED_RECORDS:
        m=normalize(ingest(raw)); p=translate(build_ir(m,a),a); preds[m["id"]]=p
        lib.append(make_signature(m,p,corr,a))
    return lib,preds,a

def demo():
    lib,preds,a=build_library()
    json.dump({k:v for k,v in preds.items()},open("predictions_frozen.json","w"),indent=1)
    json.dump([asdict(s) for s in lib],open("library_v0.json","w"),indent=1)
    print("apparatus key",a.key())
    for s in lib: print(f"{s.name:42s}{s.status:14s} f_col_1={s.centers['f_col_1']:.0f}Hz loss={s.centers['loss_db_roundtrip']:.3f}dB")
    # synthetic self-test only (NOT data)
    cal=[]
    for mid in ("W-DIST","O-VEG"):
        for f,p in preds[mid].items(): cal.append(dict(material_id=mid,feature=f,pred=p["pred"],observed=p["pred"]*1.03,split="train"))
    c=Correction(); c.fit(cal)
    try: Correction().fit([dict(material_id="W-TAP",feature="f_col_1",pred=1,observed=1,split="test")])
    except PermissionError as e: print("guard ok:",e)
    lib2,_,_=build_library(c,a)
    obs={f:p["pred"]*1.03 for f,p in preds["W-TAP"].items()}
    r=recognize(obs,lib2,a); print(r); print(recite(r,lib2))
    print("empty/invalid:",recognize({},lib2,a))
if __name__=="__main__": demo()
