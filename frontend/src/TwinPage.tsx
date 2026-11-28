import { useState, useEffect, useCallback } from "react";
import { Link, useLocation } from "wouter";
import {
  Activity, Camera, History, Clock, Brain, Settings, User,
  AlertTriangle, TrendingUp, TrendingDown,
  ChevronRight, ChevronLeft, BarChart2, Target, ShieldAlert, CheckCircle2,
  Sparkles, Box
} from "lucide-react";
import HoloModel3D from "./HoloModel3D";
import { Sidebar } from "./components/Sidebar";
import type { ZoneId, ZoneRisk } from "./HoloModel3D";
import { useAuth } from "./context/AuthContext";
import { useAvatar } from "./AvatarContext";
import { fetchGoogleHealthData } from "./lib/googleHealthApi";
import { api } from "./api";
import { useClinicInsights } from "./context/ClinicInsightsContext";
import { SystemicInsightsPanel } from "./components/SystemicInsightsPanel";
import { collectAllHeatSources, aggregateHeatSources, type HeatSource, type RegionHeatSummary } from "./lib/heatMapEngine";
import { SelfReportPainModal } from "./components/SelfReportPainModal";
import { auth } from "./firebase";
import { BilateralSymmetryRadar } from "./components/BilateralSymmetryRadar";
import { GRFEstimatorPanel } from "./components/GRFEstimatorPanel";
import { SpinalSegmentationView, type SpinalSegmentData } from "./components/SpinalSegmentationView";
import { ValgusVelocityAlert } from "./components/ValgusVelocityAlert";
import { FormDecayTracker, type RepDecayData } from "./components/FormDecayTracker";

import { captureHistoryStore } from "./lib/captureHistoryStore";

// ── Zone risk colour helpers ───────────────────────────────
function riskLabel(r: number) { return r < 35 ? "Healthy" : r < 55 ? "Watch" : r < 70 ? "Elevated" : "Critical"; }
function riskColor(r: number) { return r < 35 ? "#10b981" : r < 55 ? "#f59e0b" : r < 70 ? "#f97316" : "#ef4444"; }
function riskBg(r: number)    { return r < 35 ? "bg-emerald-500/15 text-emerald-400 border-emerald-500/30" : r < 55 ? "bg-amber-500/15 text-amber-400 border-amber-500/30" : r < 70 ? "bg-orange-500/15 text-orange-400 border-orange-500/30" : "bg-red-500/15 text-red-400 border-red-500/30"; }
function overallScore(risk: ZoneRisk) {
  const vals = Object.values(risk).filter(v => v !== undefined) as number[];
  return vals.length ? Math.max(0, Math.round(100 - vals.reduce((a, b) => a + b, 0) / vals.length)) : 0;
}

// ── ALL zone IDs ──────────────────────────────────────────
const ALL_ZONES: ZoneId[] = [
  "head","neck","chest","lumbar","left_shoulder","right_shoulder",
  "left_arm","right_arm","left_forearm","right_forearm",
  "left_hip","right_hip","left_thigh","right_thigh",
  "left_knee","right_knee","left_shin","right_shin","left_ankle","right_ankle",
];

// ── Data types ────────────────────────────────────────────
type SessionData    = { session: number; date: string; label: string; zones: ZoneRisk };
type ProjectionFrame = { horizon: string; months: number; zones: ZoneRisk; withTreatment: ZoneRisk };


// ── Zone metadata (injuries, causes, actions) ─────────────
const DETAILED_ZONE_META: Record<ZoneId, { label:string; injuries:string[]; rootCause:string; immediateAction:string; longTermRisk:string }> = {
  head:           { label:"Head & Skull",   injuries:["Cervicogenic Strain","Scalp Tension"],      rootCause:"Anterior head weight moment increasing cervical spine leverage.", immediateAction:"Suboccipital release 2×60s, posture re-alignment.", longTermRisk:"Chronic tension headaches and upper trapezius fatigue." },
  neck:           { label:"Neck & Cervical Spine", injuries:["Forward Head Posture","C4/C5 Compression"], rootCause:"1.5cm anterior head shift. Linked to prolonged screen tilt.", immediateAction:"Chin tucks 3×10, deep neck flexor isometric holds.", longTermRisk:"Cervicogenic headache and spinal nerve root impingement." },
  chest:          { label:"Chest & Pectorals", injuries:["Pec Tightness","Upper Cross Syndrome"], rootCause:"Rounded shoulder posture causing internal humerus rotation.", immediateAction:"Doorway stretch 3×30s, foam roller thoracic extension.", longTermRisk:"Persistent shoulder impingement and restricted respiratory mechanics." },
  lumbar:         { label:"Lower Back (Lumbar)", injuries:["Lumbar Instability","Flexion Intolerance"], rootCause:"Core bracing deficit (48%). Excessive anterior pelvic tilt in loading.", immediateAction:"Dead bug 3×10, prone cobra 3×15. Avoid loaded flexion.", longTermRisk:"Progressive disc loading risk. Irritation at L4/L5 level." },
  left_shoulder:  { label:"Left Shoulder",  injuries:["Rotator Cuff Fatigue","Impingement Risk"],  rootCause:"Left arm force deficit (12% less than right) during overhead presses.", immediateAction:"External rotation banding 3×15, face pulls 3×20.", longTermRisk:"Supraspinatus tendonitis risk within 2 months if uncorrected." },
  right_shoulder: { label:"Right Shoulder", injuries:["Dominant Overuse Strain"],                  rootCause:"Right side compensating for left-side kinetic chain weakness.", immediateAction:"Scapular retraction squeezes 3×12, posterior capsule stretch.", longTermRisk:"Secondary rotator cuff wear due to asymmetric loading." },
  left_arm:       { label:"Left Upper Arm", injuries:["Biceps Tendon Fatigue"],                   rootCause:"Over-reliance on elbow flexors during heavy pulling exercises.", immediateAction:"Eccentric biceps curls 3×12, bicipital groove massage.", longTermRisk:"Distal biceps tendon strain under peak load." },
  right_arm:      { label:"Right Upper Arm", injuries:["Triceps Tendinitis"],                      rootCause:"Repetitive extension forces under high kinetic intensity.", immediateAction:"Triceps overhead mobility stretch 2×45s, foam roll lats.", longTermRisk:"Tendinopathy at olecranon insertion." },
  left_forearm:   { label:"Left Forearm",   injuries:["Grip Fatigue","Flexor Tightness"],         rootCause:"Limited wrist extension ROM causing flexor over-activation.", immediateAction:"Forearm flexor/extensor stretches 2×30s, wrist circles.", longTermRisk:"Medial epicondylitis (Golfer's Elbow) development." },
  right_forearm:  { label:"Right Forearm",  injuries:["Lateral Epicondylitis Strain"],             rootCause:"Excessive wrist extension during heavy gripping routines.", immediateAction:"Tyler Twist with Theraband FlexBar 3×15.", longTermRisk:"Lateral epicondylitis (Tennis Elbow) escalation." },
  left_hip:       { label:"Left Hip",       injuries:["Hip Flexor Tightness","Capsular Restriction"], rootCause:"Prolonged sitting + hip capsule restriction in movement pattern.", immediateAction:"Hip 90/90 stretch 2×60s, couch stretch daily.", longTermRisk:"Primary contributor to knee valgus and lumbar instability." },
  right_hip:      { label:"Right Hip",      injuries:["Gluteus Medius Weakness"],                  rootCause:"Bilateral tightness with right-side abductor firing lag.", immediateAction:"Clamshells 3×15, side-lying leg raises 3×12.", longTermRisk:"Asymmetric pelvic sway during single-leg support." },
  left_thigh:     { label:"Left Thigh",     injuries:["Quad Strength Deficit"],                    rootCause:"Left quad at 68% of right-side peak force output.", immediateAction:"Eccentric step-downs left side, single-leg press 3×12.", longTermRisk:"Primary driver of left knee valgus. High priority." },
  right_thigh:    { label:"Right Thigh",    injuries:["Hamstring Overuse Compensation"],           rootCause:"Compensating for left-side quad deficit during leg drive.", immediateAction:"Romanian deadlifts 3×10 focus on eccentric speed.", longTermRisk:"Hamstring strain risk during maximal deceleration." },
  left_knee:      { label:"Left Knee",      injuries:["Patellofemoral Stress","Valgus Overload"],  rootCause:"Quad weakness + hip abductor deficit causing 4.2° varus angle.", immediateAction:"Eccentric quad protocol (3×10 step-downs). Ice 15 min.", longTermRisk:"Medial compartment OA onset risk within 18 months." },
  right_knee:     { label:"Right Knee",     injuries:["Moderate Valgus Stress"],                   rootCause:"Compensatory loading from left-side weakness during squats.", immediateAction:"Hip abductor strengthening — clamshells 3×15.", longTermRisk:"Risk escalates to match left knee severity within 3 months." },
  left_shin:      { label:"Left Shin",      injuries:["Tibialis Anterior Strain"],                 rootCause:"Early heel rise compensating for dorsiflexion restriction.", immediateAction:"Ankle dorsiflexion band pulls 3×15, calf foam rolling.", longTermRisk:"Medial Tibial Stress Syndrome (Shin Splints)." },
  right_shin:     { label:"Right Shin",     injuries:["Mild Compartment Stress"],                  rootCause:"High ground reaction impact forces on firm surfaces.", immediateAction:"Soleus wall stretch 3×30s, toe raises 3×20.", longTermRisk:"Low immediate risk. Monitor foot strike mechanics." },
  left_ankle:     { label:"Left Ankle",     injuries:["Dorsiflexion Deficit (14°)"],               rootCause:"Talocrural joint restriction following past inversion sprain.", immediateAction:"Ankle mobilization over toes 2×60s, calf stretch.", longTermRisk:"Forces proximal movement compensation at knee and hip." },
  right_ankle:    { label:"Right Ankle",    injuries:["Subtalar Hypermobility"],                   rootCause:"Excessive pronation upon foot strike under heavy fatigue.", immediateAction:"Short foot exercise 3×10 holds, ankle eversion banding.", longTermRisk:"Arch collapse and plantar fascia irritation." },
};

const ZONE_META: Record<string, { label: string, desc: string, icon: any }> = {
  left_knee: { label: "L. Knee", desc: "Patellar tracking issue detected. Increased valgus stress on descent.", icon: Activity },
  right_knee: { label: "R. Knee", desc: "Stable. Good force distribution.", icon: Activity },
  lumbar: { label: "Lumbar", desc: "Mild flexion during deep squats. Monitor load.", icon: Target },
  cervical: { label: "Cervical", desc: "Forward head posture improved.", icon: Activity },
  left_shoulder: { label: "L. Shoulder", desc: "Optimal mobility. Impingement risk low.", icon: Activity },
  right_shoulder: { label: "R. Shoulder", desc: "Slight restriction in external rotation.", icon: Activity },
  left_ankle: { label: "L. Ankle", desc: "Dorsiflexion limited. Compensating via early heel rise.", icon: AlertTriangle },
  right_ankle: { label: "R. Ankle", desc: "Normal ROM.", icon: Activity },
  left_hip: { label: "L. Hip", desc: "Good internal rotation.", icon: Activity },
  right_hip: { label: "R. Hip", desc: "Tight hip flexors detected.", icon: Target },
};

function ScoreRing({ score, size }: { score: number, size: number }) {
  const norm = Math.max(0, Math.min(1000, score)) / 1000;
  const stroke = 3.5;
  const rad = (size - stroke) / 2;
  const circ = 2 * Math.PI * rad;
  const offset = circ - (norm * circ);
  let color = "#10b981";
  if (score < 500) color = "#ef4444";
  else if (score < 750) color = "#f59e0b";

  return (
    <div className="relative flex items-center justify-center" style={{ width: size, height: size }}>
      <svg width={size} height={size} className="absolute -rotate-90">
        <circle cx={size / 2} cy={size / 2} r={rad} fill="none" stroke="currentColor" strokeWidth={stroke} className="text-white/10" />
        <circle cx={size / 2} cy={size / 2} r={rad} fill="none" stroke={color} strokeWidth={stroke} strokeDasharray={circ} strokeDashoffset={offset} strokeLinecap="round" className="transition-all duration-1000 ease-out" />
      </svg>
      <div className="text-center z-10">
        <div className="font-black font-mono leading-none" style={{ fontSize: size * 0.22 }}>{score}</div>
        <div className="text-muted-foreground uppercase tracking-widest" style={{ fontSize: size * 0.09 }}>Score</div>
      </div>
    </div>
  );
}

// ══ MAIN PAGE ═════════════════════════════════════════════
export default function TwinPage() {
  const [location] = useLocation();
  const rawMode = location.replace('/', '') as "twin"|"history"|"projection";
  const mode = rawMode === "twin" ? "active" : rawMode;

  const { user, googleFitToken } = useAuth();
  const { userSex, userWeight, setUserSex, setUserHeight, setUserWeight } = useAvatar();
  const { regionalInsights, systemicInsights, isLoading: insightsLoading } = useClinicInsights();
  
  const [showCaptureToast, setShowCaptureToast] = useState(() => window.location.search.includes("captured=true"));
  const [selectedZone, setSelectedZone] = useState<ZoneId | null>(null);
  const [viewMode, setViewMode] = useState<"scan" | "3d">("3d");
  const [histCursor, setHistCursor]     = useState(0);
  const [showTreatment, setShowTreatment] = useState(false);
  const [syncedData, setSyncedData] = useState<any>(null);
  const [isSyncing, setIsSyncing] = useState(false);
  const [projIdx, setProjIdx] = useState<number>(0);

  const [liveRisk, setLiveRisk] = useState<ZoneRisk>({
    left_knee: 0, right_knee: 0, lumbar: 0, neck: 0, left_shoulder: 0, right_shoulder: 0, left_ankle: 0, right_ankle: 0, left_hip: 0, right_hip: 0
  });
  const [liveConfidence, setLiveConfidence] = useState<Record<string, string>>({});
  const [historyData, setHistoryData] = useState<any[]>([]);
  const [projections, setProjections] = useState<ProjectionFrame[]>([]);

  const [scanIngestSummary, setScanIngestSummary] = useState<string | null>(null);
  const [selfReportModalZone, setSelfReportModalZone] = useState<ZoneId | null>(null);
  const [selfReportTrigger, setSelfReportTrigger] = useState(0);

  const [showDeleteModal, setShowDeleteModal] = useState(false);
  const [isDeletingHistory, setIsDeletingHistory] = useState(false);
  const [scanFilter, setScanFilter] = useState<"biceps-curls" | "squats" | "all">("all");
  const [deepMetrics, setDeepMetrics] = useState<Record<string, any>>({});
  const [deepTelemetry, setDeepTelemetry] = useState<any>(null);
  const [dynamicRisk, setDynamicRisk] = useState<ZoneRisk | null>(null);

  const resolvedUid = user?.uid || auth.currentUser?.uid || "dev-athlete";

  const handleDeleteHistory = async () => {
    setIsDeletingHistory(true);
    try {
      const uid = resolvedUid;
      await api.deleteCaptureHistory(uid);
      if (uid !== "demo_user") {
        await api.deleteCaptureHistory("demo_user").catch(() => {});
      }
      if (uid !== "dev-athlete") {
        await api.deleteCaptureHistory("dev-athlete").catch(() => {});
      }

      // Purge session and local storage heat map & capture metrics
      sessionStorage.removeItem("lastSession");
      sessionStorage.removeItem("lastMetrics");
      sessionStorage.removeItem("lastInsights");
      sessionStorage.removeItem("lastAnnotatedImage");

      localStorage.removeItem("pt_user_pain_zone");
      localStorage.removeItem("pt_user_pain_level");
      localStorage.removeItem("pt_self_reported_pain");
      localStorage.removeItem("physiotwin_capture_insights_history");

      captureHistoryStore.clearAll(uid);

      setHistoryData([]);
      setDynamicRisk(null);
      setDeepMetrics({});
      setDeepTelemetry(null);
      setLiveRisk({
        head: 0, neck: 0, chest: 0, lumbar: 0,
        left_shoulder: 0, right_shoulder: 0, left_arm: 0, right_arm: 0,
        left_forearm: 0, right_forearm: 0, left_hip: 0, right_hip: 0,
        left_thigh: 0, right_thigh: 0, left_knee: 0, right_knee: 0,
        left_shin: 0, right_shin: 0, left_ankle: 0, right_ankle: 0
      });
      setSelectedZone(null);
      setScanIngestSummary("All capture history, digital twin metrics, and heat map data completely wiped.");
      setShowCaptureToast(true);
      setShowDeleteModal(false);
    } catch (err) {
      console.error("Failed to delete capture history:", err);
    } finally {
      setIsDeletingHistory(false);
    }
  };

  // Collect and aggregate all continuous heat sources
  const lastSessionObj = JSON.parse(sessionStorage.getItem("lastSession") || "null");
  const activeHeatSources = collectAllHeatSources({
    regionalInsights,
    userProfile: { painZone: localStorage.getItem("pt_user_pain_zone"), painLevel: localStorage.getItem("pt_user_pain_level") },
    lastSession: lastSessionObj,
  });

  const aggregatedSummary = aggregateHeatSources(activeHeatSources);

  // Merge backend risk + aggregated heat sources cleanly without losing lower/upper zone risks
  const aggregatedRiskMap: ZoneRisk = { ...liveRisk };
  for (const [zKey, summary] of Object.entries(aggregatedSummary)) {
    const k = zKey as ZoneId;
    aggregatedRiskMap[k] = Math.max(aggregatedRiskMap[k] ?? 0, summary.riskPercentage);
  }

  // Fetch Dashboard, History, Projections, and Deep Insights from real API
  const loadData = useCallback(async () => {
    try {
      const uid = resolvedUid;
      const [dash, hist, proj, deep] = await Promise.all([
        api.getDashboard(uid).catch(e => { console.error(e); return { zone_risks: {} }; }),
        api.getSessionHistory(uid).catch(e => { console.error(e); return []; }),
        api.getDynamicProjections(uid).catch(e => { console.error(e); return []; }),
        api.getDeepInsights(uid).catch(() => null),
      ]);

      if (deep?.metrics) {
        setDeepMetrics(deep.metrics);
        if (deep.metrics.task_type) {
          const t = String(deep.metrics.task_type).toLowerCase();
          if (t.includes("bicep") || t.includes("curl")) setScanFilter("biceps-curls");
          else if (t.includes("squat")) setScanFilter("squats");
          else setScanFilter("all");
        }
      } else {
        setDeepMetrics({});
      }
      setDeepTelemetry(deep?.telemetry || null);

      const initialRisk: ZoneRisk = { ...(dash.zone_risks || {}) };

      // Merge recent local posture scan if available in sessionStorage
      const rawLastSession = sessionStorage.getItem("lastSession");
      if (rawLastSession) {
        try {
          const ls = JSON.parse(rawLastSession);
          const summaryParts: string[] = [];

          if (ls.postureScore !== undefined) {
            summaryParts.push(`Posture Score: ${ls.postureScore}/100`);
          }
          if (ls.shoulderTilt !== undefined) {
            const shoulderRisk = Math.min(100, Math.round(ls.shoulderTilt * 8.5));
            initialRisk.left_shoulder = Math.max(initialRisk.left_shoulder ?? 0, shoulderRisk);
            initialRisk.right_shoulder = Math.max(initialRisk.right_shoulder ?? 0, Math.max(0, shoulderRisk - 5));
            summaryParts.push(`Shoulder Tilt: ${Number(ls.shoulderTilt).toFixed(1)}°`);
          }
          if (ls.hipTilt !== undefined) {
            const hipRisk = Math.min(100, Math.round(ls.hipTilt * 9.5));
            initialRisk.left_hip = Math.max(initialRisk.left_hip ?? 0, hipRisk);
            initialRisk.right_hip = Math.max(initialRisk.right_hip ?? 0, Math.max(0, hipRisk - 5));
            initialRisk.lumbar = Math.max(initialRisk.lumbar ?? 0, Math.min(100, Math.round(ls.hipTilt * 11)));
            summaryParts.push(`Hip Tilt: ${Number(ls.hipTilt).toFixed(1)}°`);
          }
          if (ls.headForward !== undefined) {
            initialRisk.neck = Math.max(initialRisk.neck ?? 0, Math.min(100, Math.round(ls.headForward * 10.5)));
            summaryParts.push(`Head Shift: ${Number(ls.headForward).toFixed(1)}cm`);
          }
          if (ls.rom !== undefined) {
            if (ls.rom < 85 || (ls.symmetry && ls.symmetry < 0.90)) {
              const asymStrain = Math.round((1 - (ls.symmetry || 0.95)) * 120);
              initialRisk.left_knee = Math.max(initialRisk.left_knee ?? 0, Math.min(100, 45 + asymStrain));
              initialRisk.right_knee = Math.max(initialRisk.right_knee ?? 0, Math.min(100, 35 + Math.round(asymStrain * 0.8)));
              initialRisk.left_thigh = Math.max(initialRisk.left_thigh ?? 0, Math.min(100, 38 + Math.round(asymStrain * 0.85)));
            }
            summaryParts.push(`ROM: ${Math.round(ls.rom)}°`);
          }

          if (summaryParts.length > 0) {
            setScanIngestSummary(summaryParts.join(" · "));
          }
        } catch (e) {
          console.error("Failed parsing lastSession from sessionStorage", e);
        }
      }

      setLiveRisk(initialRisk);
      const highest = Object.entries(initialRisk)
        .filter(([_, v]) => typeof v === "number" && (v as number) > 0)
        .sort((a, b) => (b[1] as number) - (a[1] as number))[0];
      if (highest && highest[0]) {
        setSelectedZone(prev => prev ?? (highest[0] as ZoneId));
      }

      if (dash.zone_confidence) {
        setLiveConfidence(dash.zone_confidence);
      }

      if (!userSex) setUserSex("Male");
      api.getUserProfile(uid).then((u) => {
        if (u) {
          if (u.height) setUserHeight(Number(u.height));
          if (u.weight) setUserWeight(Number(u.weight));
          if (u.sex) setUserSex(String(u.sex));
        }
      }).catch(() => {});

      if (hist && hist.length > 0) {
        setHistoryData([...hist].reverse());
        setHistCursor(hist.length - 1);
      } else {
        setHistoryData([]);
      }
      if (proj && proj.length > 0) {
        setProjections(proj);
      }
    } catch (e) {
      console.error("Failed to fetch Twin data", e);
    }
  }, [resolvedUid, userSex, setUserHeight, setUserSex, setUserWeight]);

  useEffect(() => {
    loadData();
  }, [loadData, selfReportTrigger]);

  useEffect(() => {
    const onUpdated = () => {
      setDynamicRisk(null);
      loadData();
    };
    window.addEventListener("twin_data_updated", onUpdated);
    window.addEventListener("twin_data_deleted", onUpdated);
    return () => {
      window.removeEventListener("twin_data_updated", onUpdated);
      window.removeEventListener("twin_data_deleted", onUpdated);
    };
  }, [loadData]);

  const handleSyncFit = async () => {
    setIsSyncing(true);
    try {
      const data = await fetchGoogleHealthData(resolvedUid);
      const updatedRisk = await api.calculateDynamicRisk(liveRisk, data);
      
      setDynamicRisk(updatedRisk);
      setSyncedData(data);
    } catch (e) {
      console.error(e);
      alert("Failed to sync Google Health data.");
    } finally {
      setIsSyncing(false);
    }
  };

  // Real projections from API (falls back to empty array until loaded)
  const activeProjections: ProjectionFrame[] = projections.length > 0 ? projections : [];

  const currentHistoryItem = historyData.length > 0 ? historyData[histCursor] : null;

  const displayRisk: ZoneRisk =
    mode === "active"     ? (dynamicRisk || (Object.keys(aggregatedSummary).length > 0 ? aggregatedRiskMap : liveRisk)) :
    mode === "history"    ? (currentHistoryItem ? { ...liveRisk, left_knee: currentHistoryItem.rom < 85 ? 80 : 40 } : liveRisk) :
    activeProjections.length > 0
      ? (showTreatment ? activeProjections[projIdx].withTreatment : activeProjections[projIdx].zones)
      : liveRisk;

  const score      = overallScore(displayRisk);
  const zoneMeta   = selectedZone ? DETAILED_ZONE_META[selectedZone as ZoneId] : undefined;
  const basicMeta  = selectedZone ? ZONE_META[selectedZone] : undefined;
  const zoneRisk   = selectedZone ? (displayRisk[selectedZone] ?? 0) : 0;

  // ── Dynamic Biomechanical Telemetry Calculation (prefer real backend telemetry) ──
  const activeLatestCapture = captureHistoryStore.getLatest(resolvedUid);
  const activeZoneRisk = selectedZone ? (displayRisk[selectedZone] ?? 0) : 0;
  const maxAnyRisk = Math.max(0, ...Object.values(displayRisk).map(v => Number(v || 0)));
  const isCleanState =
    Object.keys(aggregatedSummary).length === 0 &&
    !lastSessionObj &&
    !activeLatestCapture &&
    !deepTelemetry &&
    maxAnyRisk === 0;

  // 1. Dynamic Bilateral Symmetry Radar Joints
  const dynamicSymmetryJoints =
    Array.isArray(deepTelemetry?.joints) && deepTelemetry.joints.length > 0
      ? deepTelemetry.joints
      : isCleanState
        ? [
            { jointName: "Hip Extension", leftAngle: 0, rightAngle: 0, leftVelocity: 0, rightVelocity: 0, unit: "deg" },
            { jointName: "Knee Flexion", leftAngle: 0, rightAngle: 0, leftVelocity: 0, rightVelocity: 0, unit: "deg" },
            { jointName: "Shoulder Level", leftAngle: 0, rightAngle: 0, leftVelocity: 0, rightVelocity: 0, unit: "deg" },
            { jointName: "Valgus Deviation", leftAngle: 0, rightAngle: 0, leftVelocity: 0, rightVelocity: 0, unit: "deg" },
          ]
        : [
            {
              jointName: scanFilter === "biceps-curls" ? "Elbow Flexion" : "Hip Level",
              leftAngle: Math.round(deepMetrics?.rom_deg ? Number(deepMetrics.rom_deg) * 0.45 : 42 - (activeZoneRisk * 0.15)),
              rightAngle: Math.round(deepMetrics?.rom_deg ? Number(deepMetrics.rom_deg) * 0.48 : 48 + (activeZoneRisk * 0.08)),
              leftVelocity: Math.round(110 + (activeZoneRisk * 0.5)),
              rightVelocity: Math.round(135 + (activeZoneRisk * 0.4)),
              unit: "deg"
            },
            {
              jointName: scanFilter === "biceps-curls" ? "Shoulder Elevation" : "Knee Flexion",
              leftAngle: Math.round(deepMetrics?.rom_deg ?? (115 - (activeZoneRisk * 0.25))),
              rightAngle: Math.round((deepMetrics?.rom_deg ?? 128) * 0.96),
              leftVelocity: Math.round(210 + (activeZoneRisk * 0.8)),
              rightVelocity: Math.round(240 + (activeZoneRisk * 0.5)),
              unit: "deg"
            },
            {
              jointName: "Shoulder Alignment",
              leftAngle: parseFloat(Number(deepMetrics?.shoulder_tilt_deg ?? lastSessionObj?.shoulderTilt ?? 0).toFixed(1)),
              rightAngle: parseFloat((Number(deepMetrics?.shoulder_tilt_deg ?? lastSessionObj?.shoulderTilt ?? 0) * 0.85).toFixed(1)),
              leftVelocity: 38,
              rightVelocity: 36,
              unit: "deg"
            },
            {
              jointName: scanFilter === "biceps-curls" ? "Elbow Flare" : "Valgus Deviation",
              leftAngle: parseFloat(Number(deepMetrics?.knee_valgus_deg ?? (1.2 + (activeZoneRisk * 0.08))).toFixed(1)),
              rightAngle: parseFloat((Number(deepMetrics?.knee_valgus_deg ?? (1.0 + (activeZoneRisk * 0.03))) * 0.8).toFixed(1)),
              leftVelocity: Math.round(activeLatestCapture?.valgusVelocity ?? (35 + activeZoneRisk * 1.1)),
              rightVelocity: Math.round((activeLatestCapture?.valgusVelocity ?? (35 + activeZoneRisk)) * 0.75),
              unit: "deg"
            },
          ];

  // 2. Dynamic GRF Estimator Panel
  const userWeightKg = Number(deepTelemetry?.user_weight_kg ?? deepMetrics?.body_mass_kg ?? userWeight ?? 72);
  const dynamicPeakAccY =
    deepTelemetry?.peak_acc_y !== undefined
      ? Number(deepTelemetry.peak_acc_y)
      : isCleanState
        ? 0
        : parseFloat((2.1 + (activeZoneRisk * 0.18) + (lastSessionObj?.hipTilt ? lastSessionObj.hipTilt * 0.6 : 0)).toFixed(1));

  // 3. Dynamic Spinal Segmentation View
  const cervicalAngle = isCleanState ? 0 : Math.round(Number(deepMetrics?.head_forward_deg ?? 8) + (displayRisk.neck ?? 0) * 0.15);
  const thoracicAngle = isCleanState ? 0 : Math.round(22 + Number(deepMetrics?.trunk_lean_deg ?? 4) + (displayRisk.chest ?? 0) * 0.15);
  const lumbarAngle = isCleanState ? 0 : Math.round(16 + Number(deepMetrics?.hip_tilt_deg ?? 2) + (displayRisk.lumbar ?? 0) * 0.22);

  const dynamicSpinalSegments: SpinalSegmentData[] =
    Array.isArray(deepTelemetry?.spinal_segments) && deepTelemetry.spinal_segments.length > 0
      ? deepTelemetry.spinal_segments
      : [
          {
            region: "Cervical (Neck)",
            currentAngle: cervicalAngle,
            optimalRange: "0° - 15°",
            status: cervicalAngle > 18 ? "Warning" : cervicalAngle > 15 ? "Watch" : "Optimal",
            description: isCleanState
              ? "Awaiting posture scan."
              : cervicalAngle > 15
                ? `Forward head displacement detected (${cervicalAngle}° tilt).`
                : "Optimal cervical alignment."
          },
          {
            region: "Thoracic (Upper Back)",
            currentAngle: thoracicAngle,
            optimalRange: "20° - 40°",
            status: thoracicAngle > 42 ? "Warning" : thoracicAngle > 36 ? "Watch" : "Optimal",
            description: isCleanState
              ? "Awaiting posture scan."
              : thoracicAngle > 36
                ? `Upper thoracic strain under load (${thoracicAngle}° angle).`
                : "Thoracic extension within normal limits."
          },
          {
            region: "Lumbar (Lower Back)",
            currentAngle: lumbarAngle,
            optimalRange: "15° - 25°",
            status: lumbarAngle > 25 ? "Warning" : lumbarAngle > 22 ? "Watch" : "Optimal",
            description: isCleanState
              ? "Awaiting posture scan."
              : lumbarAngle > 25
                ? `Flexion threshold exceeded (${lumbarAngle}° angle). L4/L5 shear risk.`
                : "Lumbar lordosis well controlled."
          }
        ];

  // 4. Dynamic Valgus Velocity Alert
  const dynamicValgusVel =
    deepTelemetry?.valgus_velocity_deg_s !== undefined
      ? Math.round(Number(deepTelemetry.valgus_velocity_deg_s))
      : isCleanState
        ? 0
        : Math.round(activeLatestCapture?.valgusVelocity ?? (20 + (activeZoneRisk * 1.4) + ((displayRisk.left_knee ?? 0) * 0.9)));
  const dynamicValgusAccel =
    deepTelemetry?.angular_accel_deg_s2 !== undefined
      ? Math.round(Number(deepTelemetry.angular_accel_deg_s2))
      : isCleanState
        ? 0
        : Math.round(140 + (activeZoneRisk * 7.5));

  // 5. Dynamic Fatigue Form Decay Tracker
  const dynamicFormReps: RepDecayData[] =
    Array.isArray(deepTelemetry?.form_decay_reps) && deepTelemetry.form_decay_reps.length > 0
      ? deepTelemetry.form_decay_reps
      : isCleanState
        ? []
        : Array.from({ length: 6 }, (_, idx) => {
            const repNumber = idx + 1;
            const decayFactor = activeZoneRisk > 0 ? (activeZoneRisk * 0.30) : 12;
            const scoreVal = Math.max(50, Math.round(96 - (idx * (decayFactor / 4))));
            const valgus = parseFloat((1.5 + (idx * 0.7 * (decayFactor / 15))).toFixed(1));
            const tempo = parseFloat((1.8 + (idx * 0.18)).toFixed(1));
            return { repNumber, symmetryScore: scoreVal, valgusAngle: valgus, repTempoSec: tempo };
          });

  const topRisk = ALL_ZONES
    .map(id => ({ id, risk: liveRisk[id] ?? 0 }))
    .sort((a, b) => b.risk - a.risk)
    .slice(0, 5);

  const modeLabel =
    mode === "active"     ? "Active Sync" :
    mode === "history"    ? `Session ${histCursor + 1} — ${currentHistoryItem?.timestamp ? new Date(currentHistoryItem.timestamp).toLocaleDateString() : "—"}` :
    activeProjections.length > 0
      ? `${activeProjections[projIdx].horizon} ${showTreatment ? "(w/ treatment)" : "(no treatment)"}`
      : "Projection Loading...";

  const [mobileDrawerOpen, setMobileDrawerOpen] = useState(false);

  return (
    <div className="flex flex-col md:flex-row min-h-screen text-foreground md:overflow-hidden pb-28 md:pb-0 bg-background relative selection:bg-emerald-500 selection:text-white">
      
      {/* ── 3D / Holographic Twin Model ── */}
      <HoloModel3D 
        riskData={displayRisk}
        confidenceData={liveConfidence}
        selectedZone={selectedZone}
        onZoneClick={(id) => {
          setSelectedZone(prev => prev === id ? null : id);
          setMobileDrawerOpen(true);
        }}
        onLogPainClick={(id) => setSelfReportModalZone(id)}
        viewMode={viewMode}
        onViewModeChange={setViewMode}
        regionalInsights={regionalInsights}
        scanFilter={scanFilter}
        sessionMetrics={deepMetrics}
        poseAngles={{
          shoulderTiltDeg: Number(deepMetrics?.shoulder_tilt_deg ?? lastSessionObj?.shoulderTilt ?? 0),
          hipTiltDeg: Number(deepMetrics?.hip_tilt_deg ?? lastSessionObj?.hipTilt ?? 0),
          headForwardDeg: Number(deepMetrics?.head_forward_deg ?? lastSessionObj?.headForward ?? 0),
          trunkLeanDeg: Number(deepMetrics?.trunk_lean_deg ?? 0),
        }}
      />
      
      {/* ── Clinical Pain-Map Legend ── */}
      <div className="absolute bottom-20 md:bottom-6 left-3 md:left-[272px] pointer-events-auto z-20 bg-slate-950/85 backdrop-blur-md border border-slate-700/80 p-3 rounded-2xl flex flex-col gap-2 shadow-2xl w-56">
        <div className="flex items-center justify-between">
          <div className="text-[10px] text-slate-300 uppercase tracking-widest font-black flex items-center gap-1.5">
            <span className="w-2 h-2 rounded-full bg-amber-400 animate-pulse" /> Clinical Pain Field
          </div>
          <span className="text-[9px] font-mono font-bold text-cyan-400">
            {Object.keys(aggregatedSummary).length} Regions
          </span>
        </div>

        {/* Continuous Color Gradient Bar (Yellow -> Orange -> Red) */}
        <div className="h-2.5 w-full rounded-full bg-gradient-to-r from-yellow-400 via-orange-500 to-red-600 shadow-inner border border-white/10" />

        <div className="flex justify-between text-[9px] font-bold text-slate-300">
          <span className="text-yellow-400">Low (1-30%)</span>
          <span className="text-orange-400">Mid (30-65%)</span>
          <span className="text-red-400">High (65-100%)</span>
        </div>

        <button
          onClick={() => setSelfReportModalZone(selectedZone || "lumbar")}
          className="mt-1 w-full py-1.5 px-2 bg-amber-500/15 hover:bg-amber-500/25 border border-amber-500/30 rounded-xl text-amber-300 text-[10px] font-bold flex items-center justify-center gap-1.5 transition-all cursor-pointer"
        >
          + Log Patient Pain Score
        </button>
      </div>

      <Sidebar />

      {/* ── Floating Lab Insights Panel — anchored beside the twin ── */}
      {(systemicInsights.length > 0 || insightsLoading) && mode === "active" && (
        <div
          className="pointer-events-auto absolute left-[68px] md:left-[272px] top-1/2 -translate-y-1/2 z-20"
          style={{ maxHeight: "70vh" }}
        >
          <div className="w-[200px] md:w-[220px] bg-black/75 backdrop-blur-2xl border border-white/10 rounded-2xl shadow-2xl overflow-hidden flex flex-col" style={{ maxHeight: "70vh" }}>
            {/* Panel header */}
            <div className="flex items-center justify-between px-3 py-2.5 border-b border-white/8 shrink-0">
              <div className="flex items-center gap-1.5">
                <span className="w-1.5 h-1.5 rounded-full bg-cyan-400 animate-pulse" />
                <span className="text-[10px] font-black text-white/70 uppercase tracking-widest">Lab Insights</span>
              </div>
              {systemicInsights.filter(m => m.latest_status === "high" || m.latest_status === "low" || m.latest_status === "flagged").length > 0 && (
                <span className="text-[9px] font-black px-1.5 py-0.5 rounded-full bg-red-500/25 text-red-400 border border-red-500/30">
                  {systemicInsights.filter(m => m.latest_status === "high" || m.latest_status === "low" || m.latest_status === "flagged").length} flagged
                </span>
              )}
            </div>
            {/* Scrollable metrics */}
            <div className="overflow-y-auto scrollbar-hide p-2 flex-1">
              <SystemicInsightsPanel
                metrics={systemicInsights}
                isLoading={insightsLoading}
              />
            </div>
          </div>
        </div>
      )}

      {/* Mobile Drawer Trigger Button */}
      <div className="md:hidden fixed bottom-20 left-3 z-30 pointer-events-auto">
        <button
          onClick={() => setMobileDrawerOpen(p => !p)}
          className="flex items-center gap-2 px-3.5 py-2 rounded-2xl bg-primary text-white font-bold text-xs shadow-xl shadow-primary/30 border border-primary/50 cursor-pointer"
        >
          <BarChart2 className="w-4 h-4" />
          {mobileDrawerOpen ? "Hide Metrics" : "View Diagnostics"}
        </button>
      </div>

      {/* ── Floating Controls Layer ── */}
      <div className="pointer-events-none absolute inset-0 z-10 flex flex-col md:flex-row md:pl-64 overflow-hidden">
        
        {/* Main Center Area (Controls overlay) */}
        <div className="flex-1 min-w-0 flex flex-col relative pointer-events-none overflow-hidden">
          
          <div className="pointer-events-none flex items-center justify-between p-1 sm:p-2 shrink-0 mt-1 mx-2 sm:mx-4 gap-2 flex-wrap z-30">
            {/* View Mode Switcher + Live Camera CTA */}
            <div className="flex items-center gap-2 flex-wrap pointer-events-auto">
              <Link
                href="/capture"
                className="flex items-center gap-1.5 px-3.5 py-1.5 rounded-xl bg-gradient-to-r from-emerald-500 to-teal-500 hover:from-emerald-400 hover:to-teal-400 text-slate-950 font-black text-xs shadow-lg shadow-emerald-500/20 border border-emerald-400/50 transition-all cursor-pointer shrink-0"
              >
                <Camera className="w-4 h-4" />
                <span className="hidden sm:inline">Start Live Camera Scan</span>
                <span className="sm:hidden">Camera Scan</span>
              </Link>

              <div className="bg-black/70 backdrop-blur-xl border border-white/10 p-1 rounded-2xl flex items-center gap-1 shadow-2xl shrink-0">
                <button
                  onClick={() => setViewMode("scan")}
                  className={`px-2.5 sm:px-3 py-1.5 rounded-xl text-[11px] font-bold transition-all flex items-center gap-1 cursor-pointer ${
                    viewMode === "scan"
                      ? "bg-cyan-500/25 text-cyan-300 border border-cyan-500/50 shadow-lg shadow-cyan-500/20"
                      : "text-muted-foreground hover:text-white"
                  }`}
                >
                  <Sparkles className="w-3.5 h-3.5 text-cyan-400" /> Anatomy Scan
                </button>
                <button
                  onClick={() => setViewMode("3d")}
                  className={`px-2.5 sm:px-3 py-1.5 rounded-xl text-[11px] font-bold transition-all flex items-center gap-1 cursor-pointer ${
                    viewMode === "3d"
                      ? "bg-blue-600/30 text-blue-300 border border-blue-500/50 shadow-lg shadow-blue-500/20"
                      : "text-muted-foreground hover:text-white"
                  }`}
                >
                  <Box className="w-3.5 h-3.5 text-blue-400" /> 3D Mesh
                </button>
              </div>

              {/* Limb Target Scan Selector */}
              <div className="bg-black/70 backdrop-blur-xl border border-white/10 p-1 rounded-2xl flex items-center gap-1 shadow-2xl flex-wrap">
                <button
                  onClick={() => setScanFilter("squats")}
                  className={`px-2 py-1 rounded-xl text-[10px] sm:text-[11px] font-bold transition-all flex items-center gap-1 cursor-pointer ${
                    scanFilter === "squats"
                      ? "bg-purple-600/30 text-purple-300 border border-purple-500/50 shadow-lg shadow-purple-500/20"
                      : "text-muted-foreground hover:text-white"
                  }`}
                >
                  🏋️ Squats
                </button>
                <button
                  onClick={() => setScanFilter("biceps-curls")}
                  className={`px-2 py-1 rounded-xl text-[10px] sm:text-[11px] font-bold transition-all flex items-center gap-1 cursor-pointer ${
                    scanFilter === "biceps-curls"
                      ? "bg-amber-600/30 text-amber-300 border border-amber-500/50 shadow-lg shadow-amber-500/20"
                      : "text-muted-foreground hover:text-white"
                  }`}
                >
                  💪 Bicep Curls
                </button>
                <button
                  onClick={() => setScanFilter("all")}
                  className={`px-2 py-1 rounded-xl text-[10px] sm:text-[11px] font-bold transition-all flex items-center gap-1 cursor-pointer ${
                    scanFilter === "all"
                      ? "bg-cyan-500/25 text-cyan-300 border border-cyan-500/50 shadow-lg shadow-cyan-500/20"
                      : "text-muted-foreground hover:text-white"
                  }`}
                >
                  🔄 All Limbs
                </button>
              </div>
            </div>

            {/* Twin Score & Notification */}
            <div className="flex items-center gap-3 shrink-0 ml-auto pointer-events-auto">
              {showCaptureToast && (
                <div className="p-3.5 rounded-2xl bg-emerald-500/20 backdrop-blur-xl border border-emerald-500/40 text-emerald-300 text-xs font-bold flex items-center gap-3 shadow-2xl animate-in fade-in slide-in-from-top-3 max-w-md">
                  <CheckCircle2 className="w-5 h-5 text-emerald-400 shrink-0" />
                  <div className="leading-snug">
                    <div>Posture Scan Ingested into Digital Twin!</div>
                    <div className="text-[11px] font-normal text-emerald-200/80">
                      {scanIngestSummary || "Digital Twin updated with your live joint angles and posture alignment scan."}
                    </div>
                  </div>
                  <button 
                    onClick={() => setShowCaptureToast(false)} 
                    className="ml-auto text-emerald-400/60 hover:text-white p-1 transition-colors cursor-pointer"
                  >
                    ✕
                  </button>
                </div>
              )}
              
              <div className="flex items-center gap-3 bg-black/40 backdrop-blur-xl border border-white/10 rounded-2xl pr-2 pl-3 py-1 shadow-2xl shrink-0">
                <div className="text-right">
                  <div className="text-[10px] font-medium text-muted-foreground">{modeLabel}</div>
                  <div className="text-xs font-black">Twin Score</div>
                </div>
                <ScoreRing score={score} size={48} />
              </div>
            </div>
          </div>

          <div className="flex-1 min-h-0" />

          {/* Bottom scrubbers */}
          {mode === "history" && (
            <div className="pointer-events-auto m-4 p-4 bg-black/50 backdrop-blur-2xl border border-white/10 rounded-3xl shadow-2xl">
              <div className="flex items-center justify-between text-[11px] font-bold text-muted-foreground mb-3">
                <span>{historyData.length > 0 ? new Date(historyData[0].timestamp).toLocaleDateString() : "Start"}</span>
                <span className="text-white text-sm bg-white/10 px-3 py-1 rounded-full">
                  Session {histCursor + 1}{currentHistoryItem?.task_type ? ` — ${currentHistoryItem.task_type}` : ""}
                </span>
                <span>{historyData.length > 0 ? new Date(historyData[historyData.length-1].timestamp).toLocaleDateString() : "Now"}</span>
              </div>
              <input type="range" min={0} max={Math.max(0, historyData.length-1)} value={histCursor}
                onChange={e => setHistCursor(Number(e.target.value))} className="w-full accent-primary h-2 bg-white/10 rounded-lg appearance-none cursor-pointer" />
            </div>
          )}

          {mode === "projection" && (
            <div className="pointer-events-auto m-4 p-4 bg-background/80 backdrop-blur-2xl border border-border/50 rounded-2xl flex flex-wrap items-center gap-4 justify-center">
              <div className="flex gap-2 bg-secondary/30 rounded-xl p-1 border border-border/40">
                {activeProjections.map((p, i) => (
                  <button key={i} onClick={() => setProjIdx(i)}
                    className={`px-4 py-2 rounded-md text-sm font-medium transition-all
                      ${projIdx===i ? "bg-background text-foreground shadow-sm" : "text-muted-foreground hover:text-foreground hover:bg-white/5"}`}>
                    {p.horizon}
                  </button>
                ))}
              </div>
              <div className="w-px h-8 bg-border/50" />
              <button onClick={() => setShowTreatment(p => !p)}
                className={`flex items-center gap-3 px-5 py-2.5 rounded-lg text-sm font-medium border transition-all
                  ${showTreatment
                    ? "bg-emerald-500/10 border-emerald-500/20 text-emerald-500"
                    : "bg-secondary/20 border-border/40 text-muted-foreground hover:text-foreground"}`}>
                <div className={`w-2.5 h-2.5 rounded-full ${showTreatment ? "bg-emerald-500" : "bg-muted-foreground"}`} />
                {showTreatment ? "With Physio Treatment" : "No Treatment (Decline)"}
              </button>
            </div>
          )}
        </div>

        {/* ── Right Panel ── */}
        <aside className={`pointer-events-auto ${mobileDrawerOpen ? 'fixed inset-x-0 bottom-0 max-h-[85vh] z-40 rounded-t-3xl border-t' : 'hidden'} md:flex md:relative md:max-h-none md:rounded-none md:border-t-0 w-full md:w-[340px] xl:w-[380px] bg-[#070A12]/95 backdrop-blur-2xl md:border-l border-white/10 flex-col h-full overflow-hidden shrink-0 min-w-0 shadow-2xl`}>
          {/* Mobile Drawer Handle & Close */}
          <div className="md:hidden flex items-center justify-between px-5 py-3.5 border-b border-white/10 sticky top-0 bg-[#070A12] z-10 shrink-0">
            <div className="text-xs font-bold text-slate-300 uppercase tracking-wider flex items-center gap-2">
              <Sparkles className="w-3.5 h-3.5 text-cyan-400" /> Biomechanical Insights
            </div>
            <button 
              onClick={() => setMobileDrawerOpen(false)}
              className="p-1 px-3 rounded-xl bg-white/10 text-xs font-bold text-white hover:bg-white/20 cursor-pointer"
            >
              Close ✕
            </button>
          </div>

          {/* ACTIVE MODE */}
          {mode === "active" && (
            <div className="p-4 sm:p-5 flex-1 overflow-y-auto min-h-0 space-y-4 pb-20 md:pb-8">
              {/* Delete All Capture History Action Card */}
              <div className="flex items-center justify-between gap-2 p-3 bg-red-500/10 border border-red-500/25 rounded-2xl shadow-lg">
                <div className="flex items-center gap-2 text-xs font-bold text-red-300">
                  <AlertTriangle className="w-4 h-4 text-red-400 shrink-0" />
                  <span>Capture & Heat Map Data</span>
                </div>
                <button
                  onClick={() => setShowDeleteModal(true)}
                  className="py-1.5 px-3 bg-red-500/20 hover:bg-red-500/35 border border-red-500/40 rounded-xl text-red-200 font-extrabold text-xs flex items-center gap-1.5 transition-all cursor-pointer shadow-md shrink-0"
                >
                  Delete All History
                </button>
              </div>

              {(zoneMeta || basicMeta) ? (
                <div className="anim-up space-y-4">
                  {/* Header & Score Bar */}
                  <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 sm:p-5 shadow-xl">
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0 flex-1">
                        <div className="text-[10px] font-black text-cyan-400 uppercase tracking-widest mb-1">Anatomical Region</div>
                        <h2 className="font-black text-xl sm:text-2xl tracking-tight text-white break-words">{zoneMeta?.label || basicMeta?.label || selectedZone}</h2>
                        <div className="flex items-center gap-2 mt-2.5 flex-wrap">
                          <span className={`text-[11px] font-black px-3 py-1 rounded-full border ${riskBg(zoneRisk)}`}>{riskLabel(zoneRisk)}</span>
                          <span className="font-mono text-lg sm:text-xl font-black shrink-0" style={{ color: riskColor(zoneRisk) }}>{zoneRisk}% Strain</span>
                        </div>
                      </div>
                      <button onClick={() => setSelectedZone(null)} className="w-8 h-8 rounded-full bg-slate-800 hover:bg-slate-700 text-slate-300 hover:text-white flex items-center justify-center transition-colors cursor-pointer shrink-0 mt-0.5">✕</button>
                    </div>
                    <div className="h-2 bg-slate-950 rounded-full mt-4 overflow-hidden border border-white/5">
                      <div className="h-full rounded-full transition-all duration-700" style={{ width:`${zoneRisk}%`, background:riskColor(zoneRisk) }} />
                    </div>
                  </div>

                  {/* Contributing Pain Sources Breakdown */}
                  {selectedZone && aggregatedSummary[selectedZone]?.sources && aggregatedSummary[selectedZone].sources.length > 0 && (
                    <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                      <div className="text-[10px] font-black text-cyan-400 uppercase tracking-widest mb-2 flex items-center justify-between">
                        <span>Contributing Pain Sources</span>
                        <span className="text-[9px] font-mono text-slate-400">
                          {aggregatedSummary[selectedZone].sources.length} active
                        </span>
                      </div>
                      <div className="space-y-2">
                        {aggregatedSummary[selectedZone].sources.map(src => (
                          <div key={src.id} className="bg-slate-950 border border-slate-800 rounded-xl p-2.5 text-xs">
                            <div className="flex justify-between items-center mb-1">
                              <span className="font-bold text-white flex items-center gap-1.5 break-words">
                                <span className={`w-2 h-2 rounded-full shrink-0 ${src.source === 'clinicInsight' ? 'bg-purple-400' : src.source === 'selfReportedPain' ? 'bg-amber-400 animate-pulse' : src.source === 'postureScan' ? 'bg-cyan-400' : 'bg-emerald-400'}`} />
                                {src.label}
                              </span>
                              <span className="font-mono font-black text-amber-400 shrink-0 ml-2">
                                {Math.round(src.intensity * 100)}%
                              </span>
                            </div>
                            <div className="text-[11px] text-slate-300 leading-snug break-words">{src.detail}</div>
                            <div className="text-[9px] text-slate-500 mt-1 font-mono">{src.timestamp}</div>
                          </div>
                        ))}
                      </div>

                      <button
                        onClick={() => setSelfReportModalZone(selectedZone)}
                        className="w-full mt-3 py-2 px-3 bg-amber-500/15 hover:bg-amber-500/25 border border-amber-500/30 rounded-xl text-amber-300 font-extrabold text-xs flex items-center justify-center gap-1.5 transition-all cursor-pointer shadow-md"
                      >
                        + Update Self-Reported Pain
                      </button>
                    </div>
                  )}

                  {/* Active Issues */}
                  {zoneMeta?.injuries && zoneMeta.injuries.length > 0 && (
                    <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                      <div className="text-[10px] font-black text-slate-400 uppercase tracking-widest mb-2.5">Active Anatomical Issues</div>
                      <div className="space-y-2">
                        {zoneMeta.injuries.map(inj => (
                          <div key={inj} className="flex items-center gap-3 text-xs font-bold text-amber-300 bg-amber-500/10 border border-amber-500/20 px-3.5 py-2.5 rounded-xl break-words">
                            <AlertTriangle className="w-4 h-4 text-amber-400 shrink-0" />
                            <span className="break-words min-w-0 flex-1">{inj}</span>
                          </div>
                        ))}
                      </div>
                    </div>
                  )}

                  {/* Diagnostic Reasoning */}
                  {zoneMeta?.rootCause && (
                    <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                      <div className="text-[10px] font-black text-amber-400 uppercase tracking-widest mb-2 flex items-center gap-1.5">
                        <Activity className="w-3.5 h-3.5 shrink-0" /> Diagnostic Biomechanical Reasoning
                      </div>
                      <p className="text-xs text-slate-300 leading-relaxed bg-slate-950 p-3 rounded-xl border border-slate-800/80 mb-2.5 break-words">
                        {zoneMeta.rootCause}
                      </p>
                      <div className="bg-amber-500/10 border border-amber-500/20 rounded-xl p-3 text-xs leading-relaxed break-words">
                        <span className="text-amber-400 font-bold">Workout &amp; Motion Correlation:</span>{" "}
                        {deepMetrics?.task_type
                          ? `Observed during ${String(deepMetrics.task_type).replace(/_/g, " ")} (${deepMetrics.movement_speed || "active scan"}) with ${zoneRisk}% localized joint strain.`
                          : scanIngestSummary
                            ? scanIngestSummary
                            : `Localized strain index is ${zoneRisk}%. Complete a Live Vision capture to correlate workload and joint symmetry.`}
                      </div>
                    </div>
                  )}

                  {/* Immediate Action */}
                  {zoneMeta?.immediateAction && (
                    <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                      <div className="text-[10px] font-black text-cyan-400 uppercase tracking-widest mb-2 flex items-center gap-1.5">
                        <Brain className="w-3.5 h-3.5" /> Clinical Immediate Action
                      </div>
                      <p className="text-xs text-cyan-100/90 bg-cyan-500/10 border border-cyan-500/20 p-3 rounded-xl leading-relaxed break-words">
                        {zoneMeta.immediateAction}
                      </p>
                    </div>
                  )}

                  {/* Long Term Risk */}
                  {zoneMeta?.longTermRisk && (
                    <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                      <div className="text-[10px] font-black text-red-400 uppercase tracking-widest mb-2 flex items-center gap-1.5">
                        <ShieldAlert className="w-3.5 h-3.5 shrink-0" /> Long-Term Risk if Ignored
                      </div>
                      <p className="text-xs text-red-200/80 bg-red-500/10 border border-red-500/20 p-3 rounded-xl leading-relaxed break-words">
                        {zoneMeta.longTermRisk}
                      </p>
                    </div>
                  )}

                  {/* Historical Log & Trend Section for Selected Body Part */}
                  <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                    <div className="text-[10px] font-black text-cyan-400 uppercase tracking-widest mb-2.5 flex items-center justify-between">
                      <span className="flex items-center gap-1.5">
                        <History className="w-3.5 h-3.5 text-cyan-400" /> Historical Log & Trend
                      </span>
                      <span className="text-[9px] font-mono text-emerald-400 bg-emerald-500/15 border border-emerald-500/30 px-2 py-0.5 rounded-full font-bold">
                        {historyData.length > 0 ? `${historyData.length} Logs` : "0 Logs"}
                      </span>
                    </div>

                    <div className="space-y-2">
                      {historyData.length > 0 ? (
                        historyData.slice(-3).map((item, idx) => (
                          <div key={idx} className="bg-slate-950 border border-slate-800 rounded-xl p-2.5 flex justify-between items-center text-xs">
                            <div>
                              <div className="font-bold text-slate-200">
                                {item.timestamp ? new Date(item.timestamp).toLocaleDateString() : `Session ${idx + 1}`}
                              </div>
                              <div className="text-[10px] text-slate-400">{item.task_type || "Kinematic Posture Scan"}</div>
                            </div>
                            <div className="text-right font-mono">
                              <span className="font-black text-amber-400 text-sm">{zoneRisk}% Strain</span>
                              <div className="text-[9px] text-emerald-400">Recorded Session</div>
                            </div>
                          </div>
                        ))
                      ) : (
                        <div className="p-3.5 text-center bg-slate-950/60 border border-slate-800/80 rounded-xl text-slate-400 text-xs">
                          No scan logs recorded for this zone yet. Start a camera capture to track historical trends.
                        </div>
                      )}
                    </div>

                    <button
                      onClick={() => setShowDeleteModal(true)}
                      className="w-full mt-3 py-2 px-3 bg-red-500/15 hover:bg-red-500/25 border border-red-500/30 rounded-xl text-red-300 font-extrabold text-xs flex items-center justify-center gap-1.5 transition-all cursor-pointer shadow-md"
                    >
                      <AlertTriangle className="w-3.5 h-3.5 text-red-400" /> Delete All Capture History
                    </button>
                  </div>

                  {!zoneMeta && basicMeta && (
                     <div className="bg-slate-900/90 border border-slate-800 rounded-2xl p-4 shadow-xl">
                       <div className="text-[10px] font-black text-slate-400 uppercase tracking-widest mb-2">Zone Overview</div>
                       <p className="text-xs text-slate-300 leading-relaxed bg-slate-950 p-3 rounded-xl border border-slate-800">{basicMeta.desc}</p>
                     </div>
                  )}
                </div>
              ) : (
                <>
                  <div className="text-[11px] font-black text-muted-foreground uppercase tracking-widest mb-3">Highest Risk Zones</div>
                  <p className="text-sm text-muted-foreground mb-6 leading-relaxed">Select any glowing red body part on the 3D model, or pick from the list below to see injury root causes and treatment plans.</p>
                  <div className="space-y-2">
                    {topRisk.map(({ id, risk }) => (
                      <button key={id} onClick={() => setSelectedZone(id)}
                        className="w-full flex items-center gap-4 px-4 py-3.5 rounded-2xl bg-white/5 hover:bg-white/10 text-sm text-left transition-all border border-transparent hover:border-white/10">
                        <div className="w-3 h-3 rounded-full shrink-0 shadow-[0_0_10px_currentColor]" style={{ background:riskColor(risk), color:riskColor(risk) }} />
                        <span className="flex-1 font-bold">{ZONE_META[id]?.label ?? id.replace(/_/g," ")}</span>
                        <div className="flex items-center gap-2">
                          <span className="font-mono font-black text-lg" style={{ color:riskColor(risk) }}>{risk}</span>
                          {risk >= 70 ? <AlertTriangle className="w-4 h-4 text-red-400" /> : <TrendingUp className="w-4 h-4 text-amber-400" />}
                        </div>
                        <ChevronRight className="w-4 h-4 text-muted-foreground" />
                      </button>
                    ))}
                  </div>

                  {/* 5 Biomechanical Capture Sub-Feature Panels */}
                  <div className="space-y-4 border-t border-slate-800/80 pt-4 mt-6">
                    <div className="text-[10px] font-black text-cyan-400 uppercase tracking-widest flex items-center gap-1.5 mb-2">
                      <Sparkles className="w-3.5 h-3.5" /> Biomechanical Telemetry Panels
                    </div>
                    <BilateralSymmetryRadar joints={dynamicSymmetryJoints} />
                    <GRFEstimatorPanel userWeightKg={userWeightKg} peakAccelerationY={dynamicPeakAccY} />
                    <SpinalSegmentationView segments={dynamicSpinalSegments} />
                    <ValgusVelocityAlert angularVelocityDegSec={dynamicValgusVel} angularAccelDegSec2={dynamicValgusAccel} />
                    <FormDecayTracker reps={dynamicFormReps} />

                    {/* Delete All Capture History Full-Width Button at Bottom of Right Panel */}
                    <div className="pt-4 mt-6 border-t border-slate-800">
                      <button
                        onClick={() => setShowDeleteModal(true)}
                        className="w-full py-3 px-4 bg-red-500/15 hover:bg-red-500/25 border border-red-500/30 rounded-2xl text-red-300 font-extrabold text-xs flex items-center justify-center gap-2 transition-all cursor-pointer shadow-xl"
                      >
                        <AlertTriangle className="w-4 h-4 text-red-400" /> Delete All Capture History
                      </button>
                    </div>
                  </div>
                </>
              )}
            </div>
          )}

          {/* HISTORY MODE */}
          {mode === "history" && (
            <div className="p-6 flex-1 overflow-y-auto scrollbar-hide">
              <div className="text-[11px] font-black text-muted-foreground uppercase tracking-widest mb-2">Injury History Timeline</div>
              <p className="text-sm text-muted-foreground mb-6 leading-relaxed">Scrub the timeline to see trauma events and long-term scar tissue accumulation.</p>
              <div className="space-y-3">
                {(["left_knee","right_knee","lumbar","left_hip","left_shoulder"] as ZoneId[]).map(id => {
                  // Use real history if available, otherwise show current risk
                  const cur  = currentHistoryItem ? (liveRisk[id] ?? 0) : (liveRisk[id] ?? 0);
                  const prev = histCursor > 0 && historyData[histCursor-1] ? (liveRisk[id] ?? 0) : cur;
                  const base = historyData.length > 0 ? (liveRisk[id] ?? 0) : cur;
                  const delta = 0; // Delta requires per-session zone data — shown when full history sync is added
                  const totalDelta = 0;
                  return (
                    <div key={id} className="rounded-2xl bg-black/40 border border-white/5 p-4">
                      <div className="flex items-center justify-between mb-3">
                        <div className="flex items-center gap-2.5">
                          <div className="w-2.5 h-2.5 rounded-full shrink-0 shadow-[0_0_8px_currentColor]" style={{ background:riskColor(cur), color:riskColor(cur) }} />
                          <span className="text-sm font-bold">{ZONE_META[id]?.label}</span>
                        </div>
                        <div className="flex items-center gap-2">
                          <span className="font-mono font-black text-lg" style={{ color:riskColor(cur) }}>{cur}</span>
                          {delta !== 0 && (
                            <span className={`text-xs font-black flex items-center gap-0.5 px-1.5 py-0.5 rounded-md ${delta>0 ? "bg-red-500/20 text-red-400" : "bg-emerald-500/20 text-emerald-400"}`}>
                              {delta > 0 ? <TrendingUp className="w-3 h-3" /> : <TrendingDown className="w-3 h-3" />}{Math.abs(delta)}
                            </span>
                          )}
                        </div>
                      </div>
                      {totalDelta > 15 && (
                        <div className="text-xs text-red-400 bg-red-500/10 p-2 rounded-lg mt-2 flex items-start gap-2 border border-red-500/20">
                          <ShieldAlert className="w-3.5 h-3.5 shrink-0 mt-0.5" />
                          <span>Cumulative trauma detected. Scar tissue accumulating due to sustained load.</span>
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>
            </div>
          )}

          {/* PROJECTION MODE */}
          {mode === "projection" && (
            <div className="p-6 flex-1 overflow-y-auto scrollbar-hide">
              <div className="text-[11px] font-black text-muted-foreground uppercase tracking-widest mb-2">
                AI Risk Forecast
              </div>
              <p className="text-sm text-muted-foreground mb-6 leading-relaxed">
                {showTreatment
                  ? "Projected trajectory with the recommended physiotherapy intervention plan."
                  : "Projected decline with NO change to current habits or training load."}
              </p>
              <div className="space-y-3">
                {(["left_knee","lumbar","left_hip","right_knee","left_thigh"] as ZoneId[]).map(id => {
                  const proj   = activeProjections[projIdx];
                  const noTx   = proj?.zones[id] ?? (liveRisk[id] ?? 0);
                  const withTx = proj?.withTreatment[id] ?? Math.max(0, (liveRisk[id] ?? 0) - 10);
                  const cur    = liveRisk[id] ?? 0;
                  const shown  = showTreatment ? withTx : noTx;
                  return (
                    <div key={id} className="rounded-2xl bg-black/40 border border-white/5 p-4">
                      <div className="flex justify-between text-sm mb-3">
                        <span className="font-bold">{ZONE_META[id]?.label}</span>
                        <div className="flex gap-4 items-center">
                          <span className="text-muted-foreground text-xs font-medium">Today: <span className="font-mono font-bold" style={{color:riskColor(cur)}}>{cur}</span></span>
                          <span className="font-mono font-black text-lg" style={{color:riskColor(shown)}}>{shown}</span>
                        </div>
                      </div>
                      <div className="relative h-2 bg-white/10 rounded-full overflow-hidden">
                        <div className="absolute h-full rounded-full opacity-20" style={{ width:`${noTx}%`, background:"#ef4444" }} />
                        <div className="h-full rounded-full transition-all duration-700" style={{ width:`${shown}%`, background: showTreatment ? "#10b981" : riskColor(noTx) }} />
                      </div>
                      <div className={`text-xs mt-2.5 font-bold flex items-center gap-1.5 ${(shown-cur)>0 ? "text-red-400" : "text-emerald-400"}`}>
                        {(shown-cur) > 0 ? <TrendingUp className="w-3.5 h-3.5" /> : <TrendingDown className="w-3.5 h-3.5" />}
                        {shown-cur > 0 ? "+" : ""}{shown-cur} from today
                        {showTreatment && (
                          <span className="ml-auto text-muted-foreground font-medium">
                            saves {noTx-withTx} pts
                          </span>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          )}

          {/* LEADERBOARD MODE REMOVED */}

          {/* Footer navigation removed as requested */}
        </aside>
      </div>

      {/* ── Self-Reported Pain Modal ── */}
      {selfReportModalZone && (
        <SelfReportPainModal
          zone={selfReportModalZone}
          onClose={() => setSelfReportModalZone(null)}
          onSaved={() => setSelfReportTrigger(prev => prev + 1)}
        />
      )}

      {/* ── Delete All Capture History Confirmation Modal ── */}
      {showDeleteModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/80 backdrop-blur-md animate-in fade-in">
          <div className="bg-slate-900 border border-red-500/30 rounded-3xl p-6 max-w-md w-full shadow-2xl space-y-4">
            <div className="w-12 h-12 rounded-2xl bg-red-500/20 text-red-400 flex items-center justify-center mx-auto mb-2">
              <AlertTriangle className="w-6 h-6 text-red-400" />
            </div>
            <h3 className="text-xl font-black text-white text-center">Delete All Capture History?</h3>
            <p className="text-xs text-slate-300 text-center leading-relaxed">
              This action will permanently wipe all markerless kinematic captures, posture scans, and biomechanical session logs from your Digital Twin database.
            </p>
            <div className="flex items-center gap-3 pt-2">
              <button
                onClick={() => setShowDeleteModal(false)}
                disabled={isDeletingHistory}
                className="flex-1 py-3 rounded-xl bg-slate-800 hover:bg-slate-700 text-slate-300 text-xs font-bold transition-all cursor-pointer"
              >
                Cancel
              </button>
              <button
                onClick={handleDeleteHistory}
                disabled={isDeletingHistory}
                className="flex-1 py-3 rounded-xl bg-red-600 hover:bg-red-500 text-white text-xs font-black uppercase tracking-wider transition-all cursor-pointer shadow-lg shadow-red-600/30"
              >
                {isDeletingHistory ? "Deleting..." : "Yes, Delete All"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
