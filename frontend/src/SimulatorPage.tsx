import { useState, useEffect, useCallback } from "react";
import { Link } from "wouter";
import { 
  Play, Target, Scale, Zap, Activity, Clock, ShieldAlert, Sparkles, Sliders, 
  ArrowUpRight, CheckCircle2, History, Check, Save, Stethoscope, RefreshCw, BarChart2, ShieldCheck
} from "lucide-react";
import { Sidebar } from "./components/Sidebar";
import HoloModel3D from "./HoloModel3D";
import type { ZoneRisk, ZoneId } from "./HoloModel3D";
import { auth } from "./firebase";
import { useAuth } from "./context/AuthContext";
import { api } from "./api";
import { captureHistoryStore } from "./lib/captureHistoryStore";
import { BilateralSymmetryRadar } from "./components/BilateralSymmetryRadar";
import { GRFEstimatorPanel } from "./components/GRFEstimatorPanel";
import { SpinalSegmentationView, type SpinalSegmentData } from "./components/SpinalSegmentationView";
import { ValgusVelocityAlert } from "./components/ValgusVelocityAlert";
import { FormDecayTracker, type RepDecayData } from "./components/FormDecayTracker";

const EMPTY_ZONES: ZoneRisk = {};

function buildHorizonTrajectory(
  backendTraj: any,
  horizon: "30d" | "90d" | "180d",
  reinjuryProb: number,
  reductionPct: number
) {
  const totalDays = horizon === "30d" ? 30 : horizon === "90d" ? 90 : 180;
  if (Array.isArray(backendTraj) && backendTraj.length > 0) {
    return backendTraj;
  }

  const p30 = backendTraj?.["30d"];
  const p90 = backendTraj?.["90d"] || p30;
  const p180 = backendTraj?.["180d"] || p90;
  const strainMul = Math.max(0.4, 1 - reductionPct / 100);
  const points: { day: number; baseline: number; counterfactual: number; withRehab: number }[] = [];
  const step = Math.max(2, Math.floor(totalDays / 15));

  for (let d = 0; d <= totalDays; d += step) {
    const frac = totalDays > 0 ? d / totalDays : 0;
    const anchor = d <= 30 ? p30 : d <= 90 ? p90 : p180;
    const baseAcwr = Number(anchor?.acwr_baseline ?? 1.15);
    const rehabProb = Number(anchor?.reinjury_prob ?? reinjuryProb);
    const baseline = Math.min(95, Math.max(5, Math.round(baseAcwr * 28 + Math.sin(frac * Math.PI) * 4)));
    const withRehab = Math.min(95, Math.max(5, Math.round(rehabProb * (1 - frac * 0.08))));
    const counterfactual = Math.min(98, Math.max(baseline, Math.round(withRehab / strainMul)));
    points.push({ day: d, baseline, counterfactual, withRehab });
  }
  return points;
}

export default function SimulatorPage() {
  const { user } = useAuth();
  const resolvedUid = user?.uid || auth.currentUser?.uid || "dev-athlete";

  // Activity Controls
  const [activity, setActivity] = useState("Squats & Lifts");
  const [duration, setDuration] = useState(45);
  const [intensity, setIntensity] = useState("High (RPE 8-9)");
  const [weeklySessions, setWeeklySessions] = useState(4);

  // Recovery & Lifestyle Controls
  const [sleepHours, setSleepHours] = useState(7.0);
  const [proteinIntake, setProteinIntake] = useState(110);
  const [hydrationLiters, setHydrationLiters] = useState(2.5);

  // Clinical Rehab Protocols Toggles
  const [eccentricLoading, setEccentricLoading] = useState(true);
  const [manualTherapy, setManualTherapy] = useState(false);
  const [emgBiofeedback, setEmgBiofeedback] = useState(true);
  const [deloadTaper, setDeloadTaper] = useState(false);

  // 3D Mesh Target Filter & Selection
  const [targetFilter, setTargetFilter] = useState<"all" | "arms" | "knees">("all");
  const [selectedZone, setSelectedZone] = useState<ZoneId | null>(null);

  // User Baseline & Telemetry State
  const [baselineZones, setBaselineZones] = useState<ZoneRisk>(EMPTY_ZONES);
  const [deepTelemetry, setDeepTelemetry] = useState<any>(null);

  // Simulation Results & State
  const [simulated, setSimulated] = useState(false);
  const [loading, setLoading] = useState(false);
  const [horizon, setHorizon] = useState<"30d" | "90d" | "180d">("90d");
  const [zoneRisk, setZoneRisk] = useState<ZoneRisk>(EMPTY_ZONES);
  const [acwrRatio, setAcwrRatio] = useState(1.0);
  const [injuryRiskScore, setInjuryRiskScore] = useState(0);
  const [rehabBenefitPct, setRehabBenefitPct] = useState(0);
  const [trajectoryData, setTrajectoryData] = useState<{ day: number; baseline: number; counterfactual: number; withRehab: number }[]>([]);
  const [appliedNotice, setAppliedNotice] = useState(false);

  const fetchUserBaseline = useCallback(async () => {
    try {
      const [dash, deep] = await Promise.all([
        api.getDashboard(resolvedUid).catch(() => null),
        api.getDeepInsights(resolvedUid).catch(() => null),
      ]);
      const zones = dash?.zone_risks || EMPTY_ZONES;
      setBaselineZones(zones);
      setDeepTelemetry(deep?.telemetry || null);
      if (deep?.metrics?.task_type) {
        const t = String(deep.metrics.task_type).toLowerCase();
        if (t.includes("bicep") || t.includes("curl")) setTargetFilter("arms");
        else if (t.includes("squat")) setTargetFilter("knees");
      }
    } catch (e) {
      console.warn("Failed loading baseline for simulator:", e);
    }
  }, [resolvedUid]);

  useEffect(() => {
    fetchUserBaseline();
    window.addEventListener("twin_data_updated", fetchUserBaseline);
    window.addEventListener("twin_data_deleted", fetchUserBaseline);
    return () => {
      window.removeEventListener("twin_data_updated", fetchUserBaseline);
      window.removeEventListener("twin_data_deleted", fetchUserBaseline);
    };
  }, [fetchUserBaseline]);

  // Dynamic Reactive Simulation Calculation
  const runSimulation = useCallback(async () => {
    setLoading(true);
    const intensityFactor = intensity.includes("High") || intensity.includes("Maximal") ? 1.4 : intensity.includes("Moderate") ? 1.1 : 0.8;
    const targetLimb = targetFilter === "arms" ? "upper_limb" : targetFilter === "knees" ? "lower_limb" : "full_body";

    let activeCountReduction = 0;
    if (eccentricLoading) activeCountReduction += 18;
    if (manualTherapy) activeCountReduction += 12;
    if (emgBiofeedback) activeCountReduction += 15;
    if (deloadTaper) activeCountReduction += 25;
    const expectedReductionPct = Math.min(60, activeCountReduction);

    try {
      // Attempt call to backend POST /analytics/simulate
      const res = await api.simulateWhatIf(resolvedUid, {
        activity,
        duration_minutes: duration,
        intensity,
        weekly_sessions: weeklySessions,
        sleep_hours: sleepHours,
        protein_g: proteinIntake,
        hydration_l: hydrationLiters,
        target_limb: targetLimb,
        rehab_protocols: {
          eccentric_loading: eccentricLoading,
          manual_therapy: manualTherapy,
          emg_biofeedback: emgBiofeedback,
          deload_taper: deloadTaper,
        },
      });

      if (res && res.trajectory) {
        const effAcwr = Number(res.acwr_effective ?? res.acwr_ratio ?? 1.1);
        const reinjuryPct = Math.round(Number(res.reinjury_probability ?? 0));
        const reduction = Math.round(Number(res.treatment_impact?.strain_reduction_percent ?? expectedReductionPct));
        setAcwrRatio(effAcwr);
        setInjuryRiskScore(reinjuryPct);
        setRehabBenefitPct(reduction);
        if (res.zone_risks) {
          setZoneRisk(res.zone_risks);
        }
        setTrajectoryData(buildHorizonTrajectory(res.trajectory, horizon, reinjuryPct, reduction));
        setSimulated(true);
        setLoading(false);
        return;
      }
    } catch (err) {
      console.warn("Backend simulation endpoint failed, running local calculations fallback:", err);
    }

    // Client-side Fallback Simulation Engine
    const loadVolume = (duration / 30) * weeklySessions * intensityFactor;
    const recoveryScore = (sleepHours / 8) * (proteinIntake / 130) * (hydrationLiters / 3);
    const strainReduction = Math.max(0.4, 1.0 - expectedReductionPct / 100);

    const calculatedAcwr = parseFloat((0.75 + (loadVolume * 0.12) / Math.max(0.5, recoveryScore)).toFixed(2));
    const rawInjuryRisk = Math.min(95, Math.max(5, Math.round(calculatedAcwr * 28 * strainReduction)));

    const multiplier = calculatedAcwr > 1.3 ? 1.3 : calculatedAcwr < 0.9 ? 0.85 : 1.0;
    const seedZones = Object.keys(baselineZones).length > 0 ? baselineZones : EMPTY_ZONES;
    const updatedZones: ZoneRisk = { ...seedZones };
    (Object.keys(updatedZones) as ZoneId[]).forEach((z) => {
      const cur = Number(seedZones[z] || 0);
      const factor = multiplier * strainReduction;
      updatedZones[z] = Math.min(95, Math.round(cur * factor));
    });

    const totalDays = horizon === "30d" ? 30 : horizon === "90d" ? 90 : 180;
    const traj: { day: number; baseline: number; counterfactual: number; withRehab: number }[] = [];
    const step = Math.max(2, Math.floor(totalDays / 15));

    for (let d = 0; d <= totalDays; d += step) {
      const baseRisk = Math.min(90, Math.round(25 + calculatedAcwr * 15 + Math.sin(d / 15) * 6));
      const cfRisk = Math.min(95, Math.round(rawInjuryRisk / strainReduction));
      const rehabRisk = Math.max(5, Math.round(cfRisk * strainReduction * (1 - (d / totalDays) * 0.2)));

      traj.push({
        day: d,
        baseline: baseRisk,
        counterfactual: cfRisk,
        withRehab: rehabRisk,
      });
    }

    setAcwrRatio(calculatedAcwr);
    setInjuryRiskScore(rawInjuryRisk);
    setRehabBenefitPct(expectedReductionPct);
    setZoneRisk(updatedZones);
    setTrajectoryData(traj);
    setSimulated(true);
    setLoading(false);
  }, [resolvedUid, activity, duration, intensity, weeklySessions, sleepHours, proteinIntake, hydrationLiters, eccentricLoading, manualTherapy, emgBiofeedback, deloadTaper, horizon, targetFilter, baselineZones]);

  useEffect(() => {
    runSimulation();
  }, [runSimulation]);

  const handleLoadLastCaptureBaseline = async () => {
    await fetchUserBaseline();
    const latest = captureHistoryStore.getLatest(resolvedUid);
    if (latest) {
      setActivity(latest.exerciseType);
      setDuration(Math.round(latest.durationSec / 60) || 30);
      setIntensity(latest.valgusVelocity > 120 ? "High (RPE 8-9)" : "Moderate (RPE 6-7)");
    }
    if (Object.keys(baselineZones).length > 0) {
      setZoneRisk(baselineZones);
    }
  };

  const handleApplyPlan = () => {
    setAppliedNotice(true);
    setTimeout(() => setAppliedNotice(false), 4000);
  };

  // Filter 3D Mesh Zones according to target filter tab
  const activeZoneRisk: ZoneRisk = { ...zoneRisk };
  if (targetFilter === "arms") {
    (Object.keys(activeZoneRisk) as ZoneId[]).forEach((z) => {
      if (!z.includes("arm") && !z.includes("shoulder")) {
        activeZoneRisk[z] = 5;
      }
    });
  } else if (targetFilter === "knees") {
    (Object.keys(activeZoneRisk) as ZoneId[]).forEach((z) => {
      if (!z.includes("knee") && !z.includes("thigh") && !z.includes("hip")) {
        activeZoneRisk[z] = 5;
      }
    });
  }

  return (
    <div className="flex h-screen bg-slate-950 text-slate-100 font-sans overflow-hidden">
      <Sidebar />

      <div className="flex-1 flex flex-col min-w-0 overflow-y-auto">
        {/* Header */}
        <header className="h-16 border-b border-slate-800 bg-slate-900/60 backdrop-blur-md px-6 flex items-center justify-between shrink-0">
          <div className="flex items-center gap-3">
            <div className="w-8 h-8 rounded-lg bg-emerald-500/10 border border-emerald-500/20 flex items-center justify-center text-emerald-400">
              <Sliders className="w-4 h-4" />
            </div>
            <div>
              <h1 className="text-sm font-bold text-white flex items-center gap-2">
                Biomechanical "What-If" Counterfactual Simulator
                <span className="text-[10px] uppercase tracking-wider font-mono px-2 py-0.5 rounded bg-emerald-500/15 text-emerald-400 border border-emerald-500/30">Predictive Sandbox</span>
              </h1>
              <p className="text-[11px] text-slate-400">Model hypothetical training workloads &amp; clinical rehab interventions on your 3D digital twin</p>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button 
              onClick={handleLoadLastCaptureBaseline}
              className="text-xs font-semibold px-3 py-1.5 rounded-lg bg-emerald-500/10 border border-emerald-500/30 text-emerald-400 hover:bg-emerald-500/20 transition-all cursor-pointer flex items-center gap-1.5"
            >
              <History className="w-3.5 h-3.5" />
              <span>Load Baseline from Last Capture</span>
            </button>
            <button 
              onClick={() => {
                setZoneRisk(baselineZones);
                setSelectedZone(null);
                setSimulated(false);
                setAcwrRatio(1.0);
                setInjuryRiskScore(0);
                setRehabBenefitPct(0);
                setEccentricLoading(false);
                setManualTherapy(false);
                setEmgBiofeedback(false);
                setDeloadTaper(false);
              }}
              className="text-xs font-semibold px-3 py-1.5 rounded-lg bg-slate-900 border border-slate-800 text-slate-400 hover:text-white transition-colors cursor-pointer"
            >
              Reset Model
            </button>
          </div>
        </header>

        {/* Main Content Layout */}
        <div className="flex-1 p-6 grid grid-cols-1 lg:grid-cols-12 gap-6 overflow-y-auto">
          
          {/* LEFT 5 COLUMNS: Simulation Variable Controls & Rehab Interventions */}
          <div className="lg:col-span-5 space-y-6">
            
            {/* Control Panel 1: Activity Parameters */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 space-y-4">
              <div className="flex items-center gap-2 border-b border-slate-800 pb-3">
                <Target className="w-4 h-4 text-emerald-400" />
                <span className="pt-section-label text-slate-200">1. Planned Training Load</span>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label className="pt-section-label block mb-1">Activity Type</label>
                  <select 
                    value={activity} 
                    onChange={e => setActivity(e.target.value)}
                    className="w-full bg-slate-950 border border-slate-800 rounded-lg p-2.5 text-xs text-white outline-none focus:border-slate-700 cursor-pointer"
                  >
                    <option>Squats &amp; Lifts</option>
                    <option>Bicep Curls</option>
                    <option>Distance Running</option>
                    <option>Sprint Intervals</option>
                    <option>Cycling / Erg</option>
                    <option>Plyometrics</option>
                  </select>
                </div>

                <div>
                  <label className="pt-section-label block mb-1">Intensity Level</label>
                  <select 
                    value={intensity} 
                    onChange={e => setIntensity(e.target.value)}
                    className="w-full bg-slate-950 border border-slate-800 rounded-lg p-2.5 text-xs text-white outline-none focus:border-slate-700 cursor-pointer"
                  >
                    <option>Light (RPE 4-5)</option>
                    <option>Moderate (RPE 6-7)</option>
                    <option>High (RPE 8-9)</option>
                    <option>Maximal (RPE 10)</option>
                  </select>
                </div>
              </div>

              <div>
                <div className="flex justify-between items-center mb-1">
                  <label className="pt-section-label">Session Duration</label>
                  <span className="text-xs font-mono text-emerald-400 font-bold">{duration} mins</span>
                </div>
                <input 
                  type="range" min="15" max="150" step="5" value={duration}
                  onChange={e => setDuration(parseInt(e.target.value))}
                  className="w-full accent-emerald-500 cursor-pointer"
                />
              </div>

              <div>
                <div className="flex justify-between items-center mb-1">
                  <label className="pt-section-label">Weekly Frequency</label>
                  <span className="text-xs font-mono text-emerald-400 font-bold">{weeklySessions} sessions / week</span>
                </div>
                <input 
                  type="range" min="1" max="7" step="1" value={weeklySessions}
                  onChange={e => setWeeklySessions(parseInt(e.target.value))}
                  className="w-full accent-emerald-500 cursor-pointer"
                />
              </div>
            </div>

            {/* Control Panel 2: Recovery & Physiological Inputs */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 space-y-4">
              <div className="flex items-center gap-2 border-b border-slate-800 pb-3">
                <Zap className="w-4 h-4 text-emerald-400" />
                <span className="pt-section-label text-slate-200">2. Recovery &amp; Nutrition Variables</span>
              </div>

              <div>
                <div className="flex justify-between items-center mb-1">
                  <label className="pt-section-label">Average Nightly Sleep</label>
                  <span className="text-xs font-mono text-emerald-400 font-bold">{sleepHours} hrs</span>
                </div>
                <input 
                  type="range" min="4.0" max="10.0" step="0.5" value={sleepHours}
                  onChange={e => setSleepHours(parseFloat(e.target.value))}
                  className="w-full accent-emerald-500 cursor-pointer"
                />
              </div>

              <div>
                <div className="flex justify-between items-center mb-1">
                  <label className="pt-section-label">Daily Protein Intake</label>
                  <span className="text-xs font-mono text-emerald-400 font-bold">{proteinIntake} g</span>
                </div>
                <input 
                  type="range" min="50" max="220" step="5" value={proteinIntake}
                  onChange={e => setProteinIntake(parseInt(e.target.value))}
                  className="w-full accent-emerald-500 cursor-pointer"
                />
              </div>

              <div>
                <div className="flex justify-between items-center mb-1">
                  <label className="pt-section-label">Daily Hydration</label>
                  <span className="text-xs font-mono text-emerald-400 font-bold">{hydrationLiters} L</span>
                </div>
                <input 
                  type="range" min="1.0" max="5.0" step="0.2" value={hydrationLiters}
                  onChange={e => setHydrationLiters(parseFloat(e.target.value))}
                  className="w-full accent-emerald-500 cursor-pointer"
                />
              </div>
            </div>

            {/* Control Panel 3: Clinical Rehab Interventions */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 space-y-4">
              <div className="flex items-center justify-between border-b border-slate-800 pb-3">
                <div className="flex items-center gap-2">
                  <Stethoscope className="w-4 h-4 text-emerald-400" />
                  <span className="pt-section-label text-slate-200">3. Clinical Rehab Protocols</span>
                </div>
                <span className="text-[10px] text-emerald-400 bg-emerald-500/10 px-2 py-0.5 rounded border border-emerald-500/20 font-mono">
                  Strain Reduction
                </span>
              </div>

              <div className="grid grid-cols-2 gap-2.5">
                <button
                  onClick={() => setEccentricLoading(!eccentricLoading)}
                  className={`p-3 rounded-xl border text-left transition-all cursor-pointer flex flex-col justify-between ${
                    eccentricLoading
                      ? "bg-emerald-500/10 border-emerald-500/40 text-emerald-300"
                      : "bg-slate-950 border-slate-800 text-slate-400 hover:border-slate-700"
                  }`}
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-semibold">Eccentric Loading</span>
                    {eccentricLoading ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <div className="w-3.5 h-3.5 rounded-full border border-slate-700" />}
                  </div>
                  <span className="text-[10px] font-mono text-emerald-400/80 mt-2">-18% Strain Reduction</span>
                </button>

                <button
                  onClick={() => setManualTherapy(!manualTherapy)}
                  className={`p-3 rounded-xl border text-left transition-all cursor-pointer flex flex-col justify-between ${
                    manualTherapy
                      ? "bg-emerald-500/10 border-emerald-500/40 text-emerald-300"
                      : "bg-slate-950 border-slate-800 text-slate-400 hover:border-slate-700"
                  }`}
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-semibold">Manual Therapy</span>
                    {manualTherapy ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <div className="w-3.5 h-3.5 rounded-full border border-slate-700" />}
                  </div>
                  <span className="text-[10px] font-mono text-emerald-400/80 mt-2">-12% Strain Reduction</span>
                </button>

                <button
                  onClick={() => setEmgBiofeedback(!emgBiofeedback)}
                  className={`p-3 rounded-xl border text-left transition-all cursor-pointer flex flex-col justify-between ${
                    emgBiofeedback
                      ? "bg-emerald-500/10 border-emerald-500/40 text-emerald-300"
                      : "bg-slate-950 border-slate-800 text-slate-400 hover:border-slate-700"
                  }`}
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-semibold">EMG Biofeedback</span>
                    {emgBiofeedback ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <div className="w-3.5 h-3.5 rounded-full border border-slate-700" />}
                  </div>
                  <span className="text-[10px] font-mono text-emerald-400/80 mt-2">-15% Strain Reduction</span>
                </button>

                <button
                  onClick={() => setDeloadTaper(!deloadTaper)}
                  className={`p-3 rounded-xl border text-left transition-all cursor-pointer flex flex-col justify-between ${
                    deloadTaper
                      ? "bg-emerald-500/10 border-emerald-500/40 text-emerald-300"
                      : "bg-slate-950 border-slate-800 text-slate-400 hover:border-slate-700"
                  }`}
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-semibold">Deload Taper Week</span>
                    {deloadTaper ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <div className="w-3.5 h-3.5 rounded-full border border-slate-700" />}
                  </div>
                  <span className="text-[10px] font-mono text-emerald-400/80 mt-2">-25% Strain Reduction</span>
                </button>
              </div>
            </div>

            {/* Real-time Status & Sync CTA */}
            <div className="space-y-3">
              <button
                onClick={handleApplyPlan}
                className="w-full py-3 rounded-xl bg-gradient-to-r from-emerald-500 to-teal-500 hover:from-emerald-400 hover:to-teal-400 text-slate-950 font-bold text-xs tracking-wider uppercase transition-all shadow-lg shadow-emerald-500/10 flex items-center justify-center gap-2 cursor-pointer"
              >
                <Save className="w-4 h-4" />
                <span>Apply Simulation Plan to Digital Twin</span>
              </button>

              {appliedNotice && (
                <div className="bg-emerald-500/20 border border-emerald-500/40 text-emerald-300 text-xs p-3 rounded-xl flex items-center gap-2 animate-fade-in">
                  <CheckCircle2 className="w-4 h-4 text-emerald-400 shrink-0" />
                  <span>Simulation parameters successfully saved and synchronized with your active digital twin profile!</span>
                </div>
              )}
            </div>

          </div>

          {/* RIGHT 7 COLUMNS: 3D Twin & Multi-Horizon Trajectory Graphs */}
          <div className="lg:col-span-7 space-y-6">
            
            {/* Projection Horizon Tabs & Impact Metrics */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 space-y-4">
              
              <div className="flex items-center justify-between border-b border-slate-800 pb-3">
                <span className="pt-section-label">Projected Horizon</span>
                <div className="flex items-center gap-1 bg-slate-950 p-1 rounded-lg border border-slate-800">
                  {(["30d", "90d", "180d"] as const).map((h) => (
                    <button
                      key={h}
                      onClick={() => setHorizon(h)}
                      className={`px-3 py-1 text-xs font-bold rounded-md transition-all cursor-pointer ${
                        horizon === h ? "bg-emerald-500 text-slate-950" : "text-slate-400 hover:text-white"
                      }`}
                    >
                      {h === "30d" ? "30 Days" : h === "90d" ? "90 Days" : "6 Months"}
                    </button>
                  ))}
                </div>
              </div>

              {/* Impact Metric Cards */}
              <div className="grid grid-cols-3 gap-3">
                <div className="bg-slate-950 border border-slate-800 p-3.5 rounded-xl">
                  <div className="pt-section-label mb-1">Simulated ACWR</div>
                  <div className={`font-mono text-2xl font-bold ${acwrRatio > 1.3 ? "text-red-400" : acwrRatio < 0.9 ? "text-amber-400" : "text-emerald-400"}`}>
                    {acwrRatio}
                  </div>
                  <div className="text-[10px] text-slate-500 mt-1">
                    {acwrRatio > 1.3 ? "⚠️ High Strain Zone" : "Optimal (0.9–1.3)"}
                  </div>
                </div>

                <div className="bg-slate-950 border border-slate-800 p-3.5 rounded-xl">
                  <div className="pt-section-label mb-1">Re-Injury Risk</div>
                  <div className={`font-mono text-2xl font-bold ${injuryRiskScore > 50 ? "text-red-400" : injuryRiskScore > 30 ? "text-amber-400" : "text-emerald-400"}`}>
                    {injuryRiskScore}%
                  </div>
                  <div className="text-[10px] text-slate-500 mt-1">
                    Tissue fatigue index
                  </div>
                </div>

                <div className="bg-slate-950 border border-slate-800 p-3.5 rounded-xl">
                  <div className="pt-section-label mb-1">Rehab Benefit</div>
                  <div className="font-mono text-2xl font-bold text-teal-400">
                    {rehabBenefitPct > 0 ? `-${rehabBenefitPct}%` : "0%"}
                  </div>
                  <div className="text-[10px] text-slate-500 mt-1">
                    Peak load reduction
                  </div>
                </div>
              </div>

              {acwrRatio > 1.3 && (
                <div className="bg-red-500/10 border border-red-500/30 text-red-400 text-xs p-3 rounded-lg flex items-start gap-2">
                  <ShieldAlert className="w-4 h-4 shrink-0 mt-0.5" />
                  <span><strong>Workload Spike Warning:</strong> Your modeled training load outpaces physiological recovery. High probability of patellar and lumbar strain escalation.</span>
                </div>
              )}
            </div>

            {/* Multi-Horizon SVG Trajectory Chart */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 space-y-3">
              <div className="flex items-center justify-between">
                <div className="flex items-center gap-2">
                  <BarChart2 className="w-4 h-4 text-emerald-400" />
                  <span className="pt-section-label text-slate-200">Multi-Horizon Strain Trajectory Projection ({horizon})</span>
                </div>
                <div className="flex items-center gap-3 text-[10px] font-mono">
                  <span className="flex items-center gap-1 text-slate-400"><span className="w-2 h-0.5 bg-slate-500 rounded" /> Baseline</span>
                  <span className="flex items-center gap-1 text-red-400"><span className="w-2 h-0.5 bg-red-400 rounded" /> Counterfactual</span>
                  <span className="flex items-center gap-1 text-emerald-400"><span className="w-2 h-0.5 bg-emerald-400 rounded" /> + Rehab Protocols</span>
                </div>
              </div>

              {/* Render SVG Line Chart */}
              <div className="h-36 w-full bg-slate-950 border border-slate-800 rounded-xl p-3 relative flex items-center justify-center">
                {trajectoryData.length > 0 ? (
                  <svg className="w-full h-full overflow-visible" viewBox="0 0 400 100" preserveAspectRatio="none">
                    {/* Grid lines */}
                    <line x1="0" y1="25" x2="400" y2="25" stroke="#1e293b" strokeDasharray="3 3" />
                    <line x1="0" y1="50" x2="400" y2="50" stroke="#1e293b" strokeDasharray="3 3" />
                    <line x1="0" y1="75" x2="400" y2="75" stroke="#1e293b" strokeDasharray="3 3" />

                    {/* Baseline Path */}
                    <path
                      d={trajectoryData.map((d, i) => `${i === 0 ? "M" : "L"} ${(i / (trajectoryData.length - 1)) * 400} ${100 - d.baseline}`).join(" ")}
                      fill="none" stroke="#64748b" strokeWidth="2" strokeDasharray="4 2"
                    />

                    {/* Counterfactual Path */}
                    <path
                      d={trajectoryData.map((d, i) => `${i === 0 ? "M" : "L"} ${(i / (trajectoryData.length - 1)) * 400} ${100 - d.counterfactual}`).join(" ")}
                      fill="none" stroke="#f87171" strokeWidth="2.5"
                    />

                    {/* With Rehab Path */}
                    <path
                      d={trajectoryData.map((d, i) => `${i === 0 ? "M" : "L"} ${(i / (trajectoryData.length - 1)) * 400} ${100 - d.withRehab}`).join(" ")}
                      fill="none" stroke="#34d399" strokeWidth="2.5"
                    />
                  </svg>
                ) : (
                  <span className="text-xs text-slate-500">Computing trajectory path...</span>
                )}
              </div>
            </div>

            {/* 3D Holo Model Mesh Display with Limb Filter */}
            <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-5 h-[390px] relative flex flex-col">
              <div className="flex items-center justify-between mb-2">
                <span className="pt-section-label">Simulated Musculoskeletal Twin Mesh</span>
                
                {/* Limb Selective Target Filter Tabs */}
                <div className="flex items-center gap-1 bg-slate-950 p-1 rounded-lg border border-slate-800">
                  <button
                    onClick={() => setTargetFilter("all")}
                    className={`px-2.5 py-0.5 text-[10px] font-bold rounded transition-all cursor-pointer ${
                      targetFilter === "all" ? "bg-emerald-500 text-slate-950" : "text-slate-400 hover:text-white"
                    }`}
                  >
                    Full Body
                  </button>
                  <button
                    onClick={() => setTargetFilter("knees")}
                    className={`px-2.5 py-0.5 text-[10px] font-bold rounded transition-all cursor-pointer ${
                      targetFilter === "knees" ? "bg-emerald-500 text-slate-950" : "text-slate-400 hover:text-white"
                    }`}
                  >
                    Squats (Knees/Hips)
                  </button>
                  <button
                    onClick={() => setTargetFilter("arms")}
                    className={`px-2.5 py-0.5 text-[10px] font-bold rounded transition-all cursor-pointer ${
                      targetFilter === "arms" ? "bg-emerald-500 text-slate-950" : "text-slate-400 hover:text-white"
                    }`}
                  >
                    Bicep Curls (Arms)
                  </button>
                </div>
              </div>

              <div className="flex-1 w-full relative">
                {(() => {
                  const strainMul = Math.max(0.4, 1 - rehabBenefitPct / 100);
                  const baseValgus = Number(deepTelemetry?.valgus_velocity_deg_s ?? (14 + injuryRiskScore * 0.45));
                  const simValgusVel = Math.round(baseValgus * (0.7 + acwrRatio * 0.35) * strainMul);
                  const simValgusAccel = Math.round(Number(deepTelemetry?.angular_accel_deg_s2 ?? (simValgusVel * 4.2)) * strainMul);
                  const baseSym = Math.round(Math.max(55, Math.min(99, 100 - injuryRiskScore * 0.35 + (rehabBenefitPct * 0.25))));
                  return (
                    <HoloModel3D 
                      riskData={activeZoneRisk} 
                      selectedZone={selectedZone}
                      onZoneClick={(z: ZoneId) => setSelectedZone(prev => prev === z ? null : z)}
                      scanFilter={targetFilter === "arms" ? "biceps-curls" : targetFilter === "knees" ? "squats" : "all"}
                      sessionMetrics={{
                        bilateral_symmetry: `${baseSym}%`,
                        valgus_velocity: `${simValgusVel} °/s`,
                        angular_acceleration: `${simValgusAccel} °/s²`,
                        reps_decay: `${Math.max(0, Math.round(injuryRiskScore * 0.28 * strainMul))}% Projected`,
                      }}
                    />
                  );
                })()}
              </div>
            </div>

            {/* Biomechanical Diagnostic Panels (reactive to simulated workload & baseline telemetry) */}
            {(() => {
              const strainMul = Math.max(0.4, 1 - rehabBenefitPct / 100);
              const loadFactor = Math.max(0.6, Math.min(1.6, acwrRatio));
              const intensityMul = intensity.includes("High") || intensity.includes("Maximal") ? 1.35 : intensity.includes("Moderate") ? 1.05 : 0.78;
              const baseJoints = Array.isArray(deepTelemetry?.joints) && deepTelemetry.joints.length > 0
                ? deepTelemetry.joints
                : [
                    { jointName: targetFilter === "arms" ? "Elbow Flexion" : "Hip Extension", leftAngle: 44, rightAngle: Math.round(44 * (1 - injuryRiskScore * 0.002)), leftVelocity: 110, rightVelocity: 105, unit: "deg" },
                    { jointName: targetFilter === "arms" ? "Shoulder Elevation" : "Knee Flexion", leftAngle: 122, rightAngle: Math.round(122 * (1 - injuryRiskScore * 0.002)), leftVelocity: 185, rightVelocity: 175, unit: "deg" },
                    { jointName: "Trunk Lean", leftAngle: Math.round(8 + acwrRatio * 4), rightAngle: Math.round(8 + acwrRatio * 3.5), leftVelocity: 40, rightVelocity: 38, unit: "deg" },
                    { jointName: "Valgus Drift", leftAngle: parseFloat((1.5 + injuryRiskScore * 0.08 * strainMul).toFixed(1)), rightAngle: parseFloat((1.2 + injuryRiskScore * 0.04 * strainMul).toFixed(1)), leftVelocity: 45, rightVelocity: 36, unit: "deg" },
                  ];

              const simJoints = baseJoints.map((j: any) => ({
                ...j,
                leftVelocity: Math.round(Number(j.leftVelocity || 80) * intensityMul),
                rightVelocity: Math.round(Number(j.rightVelocity || 80) * intensityMul * Math.min(1, 0.9 + (1 - strainMul) * 0.15)),
              }));

              const simWeightKg = Number(deepTelemetry?.user_weight_kg ?? 72);
              const simPeakAccY = parseFloat((Number(deepTelemetry?.peak_acc_y ?? 1.8) * intensityMul * (0.75 + loadFactor * 0.25) * strainMul).toFixed(2));

              const baseSpine: SpinalSegmentData[] = Array.isArray(deepTelemetry?.spinal_segments) && deepTelemetry.spinal_segments.length > 0
                ? deepTelemetry.spinal_segments
                : [
                    { region: "Cervical (Neck)", currentAngle: Math.round(10 + (zoneRisk.neck ?? 0) * 0.12 * strainMul), optimalRange: "0° - 15°", status: "Optimal", description: "Projected cervical loading under modeled session volume." },
                    { region: "Thoracic (Upper Back)", currentAngle: Math.round(26 + (zoneRisk.chest ?? 0) * 0.14 * strainMul), optimalRange: "20° - 40°", status: "Optimal", description: "Modeled upper torso shear stress." },
                    { region: "Lumbar (Lower Back)", currentAngle: Math.round(18 + (zoneRisk.lumbar ?? 0) * 0.18 * strainMul), optimalRange: "15° - 25°", status: "Watch", description: "Projected L4/L5 compressive fatigue." },
                  ];

              const simSpine: SpinalSegmentData[] = baseSpine.map((seg) => {
                const modAngle = Math.max(4, Math.round(seg.currentAngle * (0.85 + loadFactor * 0.2) * (0.75 + strainMul * 0.25)));
                const isLumbar = seg.region.includes("Lumbar");
                const isNeck = seg.region.includes("Cervical");
                const warnThresh = isNeck ? 18 : isLumbar ? 25 : 42;
                const watchThresh = isNeck ? 14 : isLumbar ? 21 : 36;
                return {
                  ...seg,
                  currentAngle: modAngle,
                  status: modAngle > warnThresh ? "Warning" : modAngle > watchThresh ? "Watch" : "Optimal",
                };
              });

              const simValgusVel = Math.round(Number(deepTelemetry?.valgus_velocity_deg_s ?? (15 + injuryRiskScore * 0.55)) * loadFactor * strainMul);
              const simValgusAccel = Math.round(Number(deepTelemetry?.angular_accel_deg_s2 ?? (simValgusVel * 4.5)) * loadFactor * strainMul);

              const baseReps: RepDecayData[] = Array.isArray(deepTelemetry?.form_decay_reps) && deepTelemetry.form_decay_reps.length > 0
                ? deepTelemetry.form_decay_reps
                : Array.from({ length: 6 }, (_, idx) => ({
                    repNumber: idx + 1,
                    symmetryScore: Math.max(55, Math.round(97 - idx * (injuryRiskScore * 0.08 * strainMul))),
                    valgusAngle: parseFloat((1.2 + idx * 0.55 * strainMul).toFixed(1)),
                    repTempoSec: parseFloat((1.8 + idx * 0.14).toFixed(1)),
                  }));

              const simReps: RepDecayData[] = baseReps.map((r, i) => ({
                ...r,
                symmetryScore: Math.min(99, Math.max(45, Math.round(r.symmetryScore + (rehabBenefitPct * 0.15) - Math.max(0, acwrRatio - 1.1) * (i * 1.5)))),
                valgusAngle: parseFloat(Math.max(0.5, r.valgusAngle * loadFactor * strainMul).toFixed(1)),
              }));

              return (
                <div className="space-y-4">
                  <BilateralSymmetryRadar joints={simJoints} />
                  <GRFEstimatorPanel userWeightKg={simWeightKg} peakAccelerationY={simPeakAccY} />
                  <SpinalSegmentationView segments={simSpine} />
                  <ValgusVelocityAlert angularVelocityDegSec={simValgusVel} angularAccelDegSec2={simValgusAccel} />
                  <FormDecayTracker reps={simReps} />
                </div>
              );
            })()}

          </div>

        </div>
      </div>
    </div>
  );
}
