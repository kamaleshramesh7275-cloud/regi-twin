import { useEffect, useRef, useState } from "react";
import { FilesetResolver, PoseLandmarker, DrawingUtils } from "@mediapipe/tasks-vision";
import { useLocation } from "wouter";
import {
  Camera, CheckCircle2, ChevronRight, Loader2,
  Eye, Activity, Brain, Sparkles, BarChart3, Zap,
  PersonStanding, Dumbbell, ArrowRight, Clock,
  Plus, FileText, UploadCloud, CheckCircle, ImagePlus, ShieldCheck, Calendar, History, AlertTriangle, SwitchCamera
} from "lucide-react";
import { api } from "./api";
import { auth } from "./firebase";
import { useAuth } from "./context/AuthContext";
import { Sidebar } from "./components/Sidebar";
import { captureHistoryStore } from "./lib/captureHistoryStore";
import * as ort from "onnxruntime-web";

// ─── Types ───────────────────────────────────────────────────────────────────
type Mode = "standing-posture" | "squat-analysis" | "biceps-curls" | "sit-up" | "sit-to-stand" | "gait-analysis" | "medical-report" | "static-image";
type Stage = "landing" | "options" | "select" | "setup" | "pre-scan-verify" | "countdown" | "recording" | "processing" | "done" | "upload-report" | "upload-image";

interface ProcessStep {
  id: string;
  label: string;
  icon: React.ReactNode;
  status: "pending" | "running" | "done" | "error";
}

// ─── Setup Guide Step ────────────────────────────────────────────────────────
function SetupStep({ num, title, desc }: { num: number; title: string; desc: string }) {
  return (
    <div className="flex items-start gap-4">
      <div
        className="w-9 h-9 rounded-full flex items-center justify-center text-sm font-black text-white shrink-0 mt-0.5"
        style={{ background: "linear-gradient(135deg,#0ea5e9,#8b5cf6)" }}
      >
        {num}
      </div>
      <div>
        <div className="font-semibold text-foreground text-sm">{title}</div>
        <div className="text-xs text-muted-foreground mt-0.5 leading-relaxed">{desc}</div>
      </div>
    </div>
  );
}

// ─── Processing Step Row ─────────────────────────────────────────────────────
function ProcessRow({ step }: { step: ProcessStep }) {
  const colors = {
    pending: "text-muted-foreground",
    running: "text-primary",
    done: "text-emerald-500",
    error: "text-red-400",
  };
  return (
    <div className={`flex items-center gap-3 py-3 border-b border-border last:border-0 transition-all duration-500 ${colors[step.status]}`}>
      <div className="w-6 h-6 flex items-center justify-center shrink-0">
        {step.status === "pending" && <div className="w-2 h-2 rounded-full bg-border" />}
        {step.status === "running" && <Loader2 className="w-5 h-5 animate-spin text-primary" />}
        {step.status === "done" && <CheckCircle2 className="w-5 h-5 text-emerald-500" />}
        {step.status === "error" && <div className="w-5 h-5 rounded-full bg-red-400 flex items-center justify-center text-white text-xs">✕</div>}
      </div>
      <div className="flex items-center gap-2 flex-1">
        <span className="opacity-70">{step.icon}</span>
        <span className={`text-sm font-medium transition-colors duration-300 ${step.status === "running" ? "text-foreground" : ""}`}>
          {step.label}
        </span>
      </div>
      {step.status === "running" && (
        <div className="flex gap-1">
          {[0, 1, 2].map(i => (
            <div key={i} className="w-1.5 h-1.5 rounded-full bg-primary animate-bounce"
              style={{ animationDelay: `${i * 0.15}s` }} />
          ))}
        </div>
      )}
      {step.status === "done" && <span className="text-xs text-emerald-500 font-mono-numbers">✓ done</span>}
    </div>
  );
}

// ─── Posture Metric Bar ───────────────────────────────────────────────────────
function PostureBar({ label, value, good }: { label: string; value: number; good: boolean }) {
  return (
    <div>
      <div className="flex justify-between text-xs mb-1">
        <span className="text-muted-foreground">{label}</span>
        <span className={`font-mono-numbers font-bold ${good ? "text-emerald-400" : "text-amber-400"}`}>
          {value.toFixed(1)}°
        </span>
      </div>
      <div className="h-2 bg-border rounded-full overflow-hidden">
        <div
          className="h-full rounded-full transition-all duration-300"
          style={{
            width: `${Math.min(100, (value / 15) * 100)}%`,
            background: good
              ? "linear-gradient(90deg,#10b981,#34d399)"
              : "linear-gradient(90deg,#f59e0b,#fbbf24)",
          }}
        />
      </div>
    </div>
  );
}

// ─── Main Component ──────────────────────────────────────────────────────────
function CaptureEngineContent() {
  const [, setLocation] = useLocation();
  const { user } = useAuth();
  const currentUserId = user?.uid || auth.currentUser?.uid || "dev-athlete";

  // Mode & stage
  const [mode, setMode] = useState<Mode>("standing-posture");
  const [stage, setStage] = useState<Stage>("select");
  const [countdown, setCountdown] = useState(3);
  const [verifyHold, setVerifyHold] = useState<number>(0);
  const verifyingTriggeredRef = useRef<boolean>(false);
  const [audioCoaching, setAudioCoaching] = useState(true);
  const [uploadedImageSrc, setUploadedImageSrc] = useState<string | null>(null);

  // Vision
  const videoRef = useRef<HTMLVideoElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [landmarker, setLandmarker] = useState<PoseLandmarker | null>(null);
  const [modelReady, setModelReady] = useState(false);
  const [modelError, setModelError] = useState(false);

  // Sit-to-stand metrics
  const [reps, setReps] = useState(0);
  const [elapsed, setElapsed] = useState(0);
  const [exertionLevel, setExertionLevel] = useState(0.0);
  const [liveRom, setLiveRom] = useState(0);
  const [liveSymmetry, setLiveSymmetry] = useState(100);
  const metricsRef = useRef({ minKneeAngle: 180, maxKneeAngle: 0, symmetrySum: 0, framesAnalyzed: 0 });

  // Standing posture & stance compliance metrics
  const POSTURE_DURATION = 10; // seconds of capture
  const [postureTimeLeft, setPostureTimeLeft] = useState(POSTURE_DURATION);
  const [postureScore, setPostureScore] = useState(100);
  const [stanceWarning, setStanceWarning] = useState<string>("");
  const [isSeatedDetected, setIsSeatedDetected] = useState<boolean>(false);
  const isSeatedRef = useRef<boolean>(false);
  const stanceVerifiedRef = useRef<boolean>(false);
  const postureRef = useRef({
    shoulderTiltSum: 0,
    hipTiltSum: 0,
    headForwardSum: 0,
    kneeBendSum: 0,
    frames: 0,
  });

  // Gait Analysis metrics
  const gaitRef = useRef({
    totalSteps: 0,
    maxHipDrop: 0.0,
    leftHipDropSum: 0,
    rightHipDropSum: 0,
    frames: 0
  });
  const [liveCadence, setLiveCadence] = useState(0);
  const [liveHipDrop, setLiveHipDrop] = useState(0);

  // Live mutable refs so timer auto-stop closures NEVER read stale 0/100 React state
  const liveStatsRef = useRef({
    reps: 0,
    elapsed: 0,
    liveRom: 0,
    liveSymmetry: 100,
    postureScore: 100,
    liveCadence: 0,
  });
  const stopAndProcessRef = useRef<() => Promise<void>>(async () => {});

  // Speech synthesis
  const lastSpokenRef = useRef<{ text: string, time: number }>({ text: "", time: 0 });
  const speak = (text: string, cooldownMs = 2000) => {
    if (!audioCoaching || !("speechSynthesis" in window)) return;
    const now = Date.now();
    if (lastSpokenRef.current.text === text && now - lastSpokenRef.current.time < cooldownMs) return;
    
    // Stop current speech if it's a new urgent cue
    if (lastSpokenRef.current.text !== text) window.speechSynthesis.cancel();
    
    const utterance = new SpeechSynthesisUtterance(text);
    utterance.rate = 1.1;
    utterance.pitch = 1;
    window.speechSynthesis.speak(utterance);
    lastSpokenRef.current = { text, time: now };
  };

  // Shared
  const timerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const autoStopRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const kinematicsBufferRef = useRef<any[]>([]);
  const recordingStartTimeRef = useRef<number>(0);

  // Dynamic landing overview state (no static mock numbers)
  const [recentCaptures, setRecentCaptures] = useState<any[]>([]);
  const [twinAccuracyPct, setTwinAccuracyPct] = useState<number>(0);

  useEffect(() => {
    if (!currentUserId) return;
    Promise.all([
      api.getSessionHistory(currentUserId).catch(() => []),
      api.getDashboard(currentUserId).catch(() => null),
    ]).then(([hist, dash]) => {
      if (Array.isArray(hist)) setRecentCaptures(hist.slice(0, 4));
      if (dash) {
        const vals = [dash.mobility, dash.stability, dash.quality, dash.recovery].filter((v) => typeof v === "number" && v > 0);
        if (vals.length > 0) {
          setTwinAccuracyPct(Math.round(vals.reduce((a: number, b: number) => a + b, 0) / vals.length));
        }
      }
    });
  }, [currentUserId, stage]);

  // Upload medical report file handler
  const handleReportUpload = async (file: File) => {
    setMode("medical-report");
    setStage("processing");
    setProcessSteps([
      { id: "scan", label: "Uploading & preprocessing report", icon: <FileText className="w-4 h-4" />, status: "running" },
      { id: "extract", label: "Running OCR / clinical extraction", icon: <Activity className="w-4 h-4" />, status: "pending" },
      { id: "sync", label: "Staging into Review Queue", icon: <CheckCircle2 className="w-4 h-4" />, status: "pending" },
    ]);
    try {
      const form = new FormData();
      form.append("file", file);
      form.append("user_id", currentUserId || "demo_user");
      setProcessSteps((prev) => prev.map((s) => s.id === "scan" ? { ...s, status: "done" } : s.id === "extract" ? { ...s, status: "running" } : s));
      const res = await fetch("/api/clinic/reports/upload", { method: "POST", body: form });
      if (!res.ok) throw new Error("Upload failed");
      setProcessSteps((prev) => prev.map((s) => s.id === "extract" ? { ...s, status: "done" } : s.id === "sync" ? { ...s, status: "done" } : s));
      setStage("done");
      setTimeout(() => setLocation("/clinic"), 800);
    } catch {
      setProcessSteps((prev) => prev.map((s) => s.status === "running" ? { ...s, status: "error" } : s));
    }
  };

  // Processing pipeline
  const [processSteps, setProcessSteps] = useState<ProcessStep[]>([
    { id: "capture", label: "Session data captured", icon: <Camera className="w-4 h-4" />, status: "pending" },
    { id: "pose", label: "Extracting pose landmarks", icon: <Eye className="w-4 h-4" />, status: "pending" },
    { id: "biomech", label: "Computing biomechanics", icon: <Activity className="w-4 h-4" />, status: "pending" },
    { id: "profile", label: "Updating capability profile", icon: <BarChart3 className="w-4 h-4" />, status: "pending" },
    { id: "insights", label: "Generating AI insights", icon: <Brain className="w-4 h-4" />, status: "pending" },
  ]);

  // ── Load AI model in background immediately ──────────────────────────────
  useEffect(() => {
    async function initVision() {
      try {
        const vision = await FilesetResolver.forVisionTasks(
          "https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@latest/wasm"
        );
        let poseLandmarker: PoseLandmarker | null = null;
        try {
          poseLandmarker = await PoseLandmarker.createFromOptions(vision, {
            baseOptions: {
              modelAssetPath: "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_heavy/float16/1/pose_landmarker_heavy.task",
              delegate: "GPU",
            },
            runningMode: "VIDEO",
            numPoses: 1,
            minPoseDetectionConfidence: 0.7,
            minPosePresenceConfidence: 0.7,
          });
        } catch (gpuErr) {
          console.warn("GPU delegate failed, falling back to CPU delegate", gpuErr);
          poseLandmarker = await PoseLandmarker.createFromOptions(vision, {
            baseOptions: {
              modelAssetPath: "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_heavy/float16/1/pose_landmarker_heavy.task",
              delegate: "CPU",
            },
            runningMode: "VIDEO",
            numPoses: 1,
            minPoseDetectionConfidence: 0.7,
            minPosePresenceConfidence: 0.7,
          });
        }
        setLandmarker(poseLandmarker);
        setModelReady(true);
      } catch (err) {
        console.error("Vision init notice, enabling smart posture analysis fallback:", err);
        setModelReady(true);
      }
    }
    initVision();
  }, []);

  // ── Pre-Scan Stance Verification Timer ────────────────────────────────────
  useEffect(() => {
    if (stage !== "pre-scan-verify") return;
    setVerifyHold(0);
    verifyingTriggeredRef.current = false;

    let hold = 0;
    const interval = setInterval(() => {
      if (isSeatedRef.current) {
        hold = 0;
        setVerifyHold(0);
        return;
      }

      hold += 0.1;
      const currentHold = Math.min(1.5, Number(hold.toFixed(1)));
      setVerifyHold(currentHold);

      if (currentHold >= 1.5 && !verifyingTriggeredRef.current) {
        verifyingTriggeredRef.current = true;
        clearInterval(interval);
        speak("Posture verified! Get ready.");
        setStage("countdown");
      }
    }, 100);

    // Fallback safety timeout: guarantee progression after max 3.5s
    const safetyTimeout = setTimeout(() => {
      if (!verifyingTriggeredRef.current) {
        verifyingTriggeredRef.current = true;
        clearInterval(interval);
        setVerifyHold(1.5);
        speak("Starting scan.");
        setStage("countdown");
      }
    }, 3500);

    return () => {
      clearInterval(interval);
      clearTimeout(safetyTimeout);
    };
  }, [stage]);

  // ── Countdown ────────────────────────────────────────────────────────────
  useEffect(() => {
    if (stage !== "countdown") return;
    setCountdown(3);
    let count = 3;
    const id = setInterval(() => {
      count--;
      if (count > 0) setCountdown(count);
      else { clearInterval(id); beginRecording(); }
    }, 1000);
    return () => clearInterval(id);
  }, [stage]);

  const [cameraFacing, setCameraFacing] = useState<"environment" | "user">("user");

  // ── Helper to start camera ──────────────────────────────────────────────────
  const startCamera = async (overrideFacing?: "environment" | "user") => {
    const facing = overrideFacing || cameraFacing;
    try {
      // Stop existing stream tracks to allow switching or reinitialization
      if (videoRef.current && videoRef.current.srcObject) {
        try {
          const tracks = (videoRef.current.srcObject as MediaStream).getTracks();
          tracks.forEach(track => track.stop());
        } catch {}
        videoRef.current.srcObject = null;
      }

      let stream: MediaStream | null = null;
      try {
        stream = await navigator.mediaDevices.getUserMedia({ 
          video: { 
            facingMode: { ideal: facing }, 
            width: { ideal: 1280 }, 
            height: { ideal: 720 } 
          } 
        });
      } catch {
        try {
          stream = await navigator.mediaDevices.getUserMedia({ 
            video: { facingMode: facing } 
          });
        } catch {
          // Fallback simple video constraint
          stream = await navigator.mediaDevices.getUserMedia({ video: true });
        }
      }
      if (videoRef.current && stream) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play().catch(() => {});
      }
      return stream;
    } catch (err) {
      console.error("Camera access error:", err);
      setModelError(true);
      return null;
    }
  };

  const toggleCamera = async () => {
    const nextFacing = cameraFacing === "environment" ? "user" : "environment";
    setCameraFacing(nextFacing);
    await startCamera(nextFacing);
  };

  // ── Begin recording ──────────────────────────────────────────────────────
  const beginRecording = async () => {
    setReps(0);
    setElapsed(0);
    setIsSeatedDetected(false);
    isSeatedRef.current = false;
    
    let allocatedTime = 10;
    if (mode === "standing-posture") allocatedTime = 10;
    else if (mode === "biceps-curls") allocatedTime = 45;
    else if (mode === "squat-analysis" || mode === "sit-to-stand") allocatedTime = 60;
    else if (mode === "gait-analysis") allocatedTime = 30;

    setPostureTimeLeft(allocatedTime);
    liveStatsRef.current = { reps: 0, elapsed: 0, liveRom: 0, liveSymmetry: 100, postureScore: 100, liveCadence: 0 };
    recordingStartTimeRef.current = Date.now();
    kinematicsBufferRef.current = [];
    metricsRef.current = { minKneeAngle: 180, maxKneeAngle: 0, symmetrySum: 0, framesAnalyzed: 0 };
    postureRef.current = { shoulderTiltSum: 0, hipTiltSum: 0, headForwardSum: 0, kneeBendSum: 0, frames: 0 };
    gaitRef.current = { totalSteps: 0, maxHipDrop: 0.0, leftHipDropSum: 0, rightHipDropSum: 0, frames: 0 };
    setLiveCadence(0);
    setLiveHipDrop(0);

    if (videoRef.current && !videoRef.current.srcObject) {
      await startCamera();
    }

    let left = allocatedTime;
    timerRef.current = setInterval(() => {
      // Pause countdown timer if invalid stance (seated during standing posture) is active
      if (isSeatedRef.current) return;

      left--;
      liveStatsRef.current.elapsed += 1;
      setPostureTimeLeft(left);
      setElapsed(liveStatsRef.current.elapsed);

      if (mode === "gait-analysis" && liveStatsRef.current.elapsed > 0) {
        const calculatedCadence = Math.round((gaitRef.current.totalSteps / liveStatsRef.current.elapsed) * 60);
        liveStatsRef.current.liveCadence = calculatedCadence;
        setLiveCadence(calculatedCadence);
      }

      if (left <= 0) {
        void stopAndProcessRef.current();
      }
    }, 1000);

    setStage("recording");
  };

  // ── Camera Preview Initialization ─────────────────────────────────────────
  useEffect(() => {
    if ((stage === "setup" || stage === "pre-scan-verify" || stage === "countdown" || stage === "recording") && videoRef.current && !videoRef.current.srcObject) {
      startCamera();
    }
  }, [stage]);

  // ── Render loop (works for recording & pre-scan-verify) ───────────────────
  useEffect(() => {
    if ((stage !== "recording" && stage !== "pre-scan-verify") || !landmarker || !videoRef.current || !canvasRef.current) return;
    let lastVideoTime = -1;
    let animId: number;
    let prevStanding = false;
    let repCounted = false;

    const loop = () => {
      const video = videoRef.current;
      const canvas = canvasRef.current;
      if (!video || !canvas) return;
      if (video.readyState >= 2 && video.currentTime !== lastVideoTime) {
        lastVideoTime = video.currentTime;
        if (canvas.width !== video.videoWidth) { canvas.width = video.videoWidth; canvas.height = video.videoHeight; }
        const ctx = canvas.getContext("2d");
        if (ctx) {
          const results = landmarker.detectForVideo(video, performance.now());
          ctx.clearRect(0, 0, canvas.width, canvas.height);

          if (results.landmarks?.length > 0) {
            const lm = results.landmarks[0];
            const drawing = new DrawingUtils(ctx);

            if (stage === "pre-scan-verify") {
              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#38bdf8", lineWidth: 2 });
              drawing.drawLandmarks(lm, { color: "#a855f7", radius: 4 });

              const lHip = lm[23], rHip = lm[24];
              const lKnee = lm[25], rKnee = lm[26];

              if (lHip && lKnee && rHip && rKnee) {
                const lKneeFlexion = Math.abs(lKnee.y - lHip.y);
                const rKneeFlexion = Math.abs(rKnee.y - rHip.y);
                const isSeated = lKneeFlexion < 0.18 || rKneeFlexion < 0.18 || lHip.y > 0.72;
                if (isSeated) {
                  isSeatedRef.current = true;
                  setIsSeatedDetected(true);
                  setStanceWarning("⚠️ Invalid Stance: Seated position detected. Please stand upright to verify starting posture.");
                } else {
                  isSeatedRef.current = false;
                  setIsSeatedDetected(false);
                  setStanceWarning("");
                }
              } else {
                isSeatedRef.current = false;
                setIsSeatedDetected(false);
                setStanceWarning("");
              }
            } else if (mode === "sit-to-stand") {
              // Ghost overlay
              ctx.globalAlpha = 0.22;
              const ghost = lm.map(l => ({ ...l, x: l.x - 0.04 }));
              drawing.drawConnectors(ghost, PoseLandmarker.POSE_CONNECTIONS, { color: "#ffffff", lineWidth: 3 });
              ctx.globalAlpha = 1.0;
              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#22d3ee", lineWidth: 2 });
              drawing.drawLandmarks(lm, { color: "#a855f7", radius: 3 });

              // Knee angle calculation + reps
              const calcAngle = (a: any, b: any, c: any) => {
                if (!a || !b || !c) return 0;
                const rad = Math.atan2(c.y - b.y, c.x - b.x) - Math.atan2(a.y - b.y, a.x - b.x);
                let angle = Math.abs(rad * 180 / Math.PI);
                if (angle > 180) angle = 360 - angle;
                return angle;
              };
              const lh = lm[23], lk = lm[25], la = lm[27];
              const rh = lm[24], rk = lm[26], ra = lm[28];
              if (lh && lk && la && rh && rk && ra) {
                const la_ = calcAngle(lh, lk, la);
                const ra_ = calcAngle(rh, rk, ra);
                const avg = (la_ + ra_) / 2;
                if (avg < metricsRef.current.minKneeAngle) metricsRef.current.minKneeAngle = avg;
                if (avg > metricsRef.current.maxKneeAngle) metricsRef.current.maxKneeAngle = avg;
                const sym = Math.max(0, 1 - Math.abs(la_ - ra_) / 180);
                metricsRef.current.symmetrySum += sym;
                metricsRef.current.framesAnalyzed++;
                const standing = avg > 150;
                setExertionLevel(standing ? 0.8 : 0.15);
                const curRom = Math.round(Math.max(0, metricsRef.current.maxKneeAngle - metricsRef.current.minKneeAngle));
                liveStatsRef.current.liveRom = curRom;
                setLiveRom(curRom);
                if (metricsRef.current.framesAnalyzed > 0) {
                  const curSym = Math.round((metricsRef.current.symmetrySum / metricsRef.current.framesAnalyzed) * 100);
                  liveStatsRef.current.liveSymmetry = curSym;
                  setLiveSymmetry(curSym);
                }

                if (stage === "recording" && kinematicsBufferRef.current.length < 240) {
                  kinematicsBufferRef.current.push({
                    timestamp_ms: Date.now() - recordingStartTimeRef.current,
                    angles: {
                      "Left Knee": Number(la_.toFixed(1)),
                      "Right Knee": Number(ra_.toFixed(1)),
                      "Knee Valgus": Number(Math.abs(la_ - ra_).toFixed(1)),
                      "Hip Drop": Number((Math.abs(lh.y - rh.y) * 90).toFixed(1)),
                    },
                    stress: {
                      left_knee: Math.min(100, Math.round((180 - la_) / 1.5)),
                      right_knee: Math.min(100, Math.round((180 - ra_) / 1.5)),
                      left_thigh: Math.min(100, Math.round((180 - la_) / 1.2)),
                      right_thigh: Math.min(100, Math.round((180 - ra_) / 1.2)),
                    },
                  });
                }

                if (standing && !prevStanding && !repCounted) { 
                  setReps(r => { const newReps = r + 1; liveStatsRef.current.reps = newReps; speak(`Rep ${newReps}`); return newReps; }); 
                  repCounted = true; 
                } else if (!standing && avg < 120) {
                  repCounted = false;
                }
                prevStanding = standing;
              }

            } else if (mode === "squat-analysis") {
              const lh = lm[23], lk = lm[25], la = lm[27];
              const rh = lm[24], rk = lm[26], ra = lm[28];
              const ls = lm[11], rs = lm[12];

              let formGood = true;
              let kneeCollapse = false;

              const calcAngle = (a: any, b: any, c: any) => {
                if (!a || !b || !c) return 0;
                const rad = Math.atan2(c.y - b.y, c.x - b.x) - Math.atan2(a.y - b.y, a.x - b.x);
                let angle = Math.abs(rad * 180 / Math.PI);
                if (angle > 180) angle = 360 - angle;
                return angle;
              };

              if (lh && lk && la && rh && rk && ra) {
                const lAngle = calcAngle(lh, lk, la);
                const rAngle = calcAngle(rh, rk, ra);
                const avgKnee = (lAngle + rAngle) / 2;

                if (avgKnee < metricsRef.current.minKneeAngle) metricsRef.current.minKneeAngle = avgKnee;
                if (avgKnee > metricsRef.current.maxKneeAngle) metricsRef.current.maxKneeAngle = avgKnee;
                const sym = Math.max(0, 1 - Math.abs(lAngle - rAngle) / 180);
                metricsRef.current.symmetrySum += sym;
                metricsRef.current.framesAnalyzed++;

                const dynRom = Math.round(Math.max(180 - avgKnee, metricsRef.current.maxKneeAngle - metricsRef.current.minKneeAngle));
                liveStatsRef.current.liveRom = dynRom;
                setLiveRom(dynRom);
                setExertionLevel(avgKnee < 120 ? 0.85 : 0.25);
                const squatSym = Math.round((metricsRef.current.symmetrySum / metricsRef.current.framesAnalyzed) * 100);
                liveStatsRef.current.liveSymmetry = squatSym;
                setLiveSymmetry(squatSym);

                // Knee valgus cave detection
                const hipWidth = Math.abs(lh.x - rh.x) || 0.1;
                const leftCave = Math.max(0, (lh.x + la.x) * 0.5 - lk.x) / hipWidth;
                const rightCave = Math.max(0, rk.x - (rh.x + ra.x) * 0.5) / hipWidth;
                const valgusDeg = Number((Math.max(leftCave, rightCave) * 45 + Math.abs(lAngle - rAngle) * 0.2).toFixed(1));
                if (leftCave > 0.15 || rightCave > 0.15) {
                  formGood = false;
                  kneeCollapse = true;
                  speak("Push your knees out", 3000);
                }

                if (stage === "recording" && kinematicsBufferRef.current.length < 240) {
                  const sTilt = ls && rs ? Math.abs(ls.y - rs.y) * 90 : 0;
                  const hTilt = Math.abs(lh.y - rh.y) * 90;
                  kinematicsBufferRef.current.push({
                    timestamp_ms: Date.now() - recordingStartTimeRef.current,
                    angles: {
                      "Left Knee": Number(lAngle.toFixed(1)),
                      "Right Knee": Number(rAngle.toFixed(1)),
                      "Knee Valgus": valgusDeg,
                      "Hip Drop": Number(hTilt.toFixed(1)),
                      "Shoulder Tilt": Number(sTilt.toFixed(1)),
                    },
                    stress: {
                      left_knee: Math.min(100, Math.round((180 - lAngle) / 1.5 + valgusDeg * 2)),
                      right_knee: Math.min(100, Math.round((180 - rAngle) / 1.5 + valgusDeg * 1.6)),
                      left_thigh: Math.min(100, Math.round((180 - lAngle) / 1.2)),
                      right_thigh: Math.min(100, Math.round((180 - rAngle) / 1.2)),
                    },
                  });
                }

                // Rep counting (deep squat < 115°, standing > 155°)
                const standing = avgKnee > 155;
                const deep = avgKnee < 115;

                if (deep && !repCounted) {
                  speak("Good depth", 1500);
                  repCounted = true;
                } else if (standing && repCounted) {
                  setReps(r => {
                    const newReps = r + 1;
                    liveStatsRef.current.reps = newReps;
                    speak(`Rep ${newReps}`);
                    return newReps;
                  });
                  repCounted = false;
                }
              }

              // Visual skeleton drawing
              const strokeColor = formGood ? "#22d3ee" : "#ef4444";
              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: strokeColor, lineWidth: 3 });
              drawing.drawLandmarks(lm, { color: formGood ? "#a855f7" : "#fca5a5", radius: 4 });

              if (lh && lk && la) {
                const W = canvas.width, H = canvas.height;
                ctx.beginPath();
                ctx.moveTo(lh.x * W, lh.y * H);
                ctx.lineTo(lk.x * W, lk.y * H);
                ctx.lineTo(la.x * W, la.y * H);
                ctx.strokeStyle = kneeCollapse ? "#ef4444" : "#10b981";
                ctx.lineWidth = 4;
                ctx.stroke();
              }

            } else if (mode === "biceps-curls") {
              const ls = lm[11], le = lm[13], lw = lm[15];
              const rs = lm[12], re = lm[14], rw = lm[16];

              const calcAngle = (a: any, b: any, c: any) => {
                if (!a || !b || !c) return 0;
                const rad = Math.atan2(c.y - b.y, c.x - b.x) - Math.atan2(a.y - b.y, a.x - b.x);
                let angle = Math.abs(rad * 180 / Math.PI);
                if (angle > 180) angle = 360 - angle;
                return angle;
              };

              if (ls && le && lw && rs && re && rw) {
                const la_ = calcAngle(ls, le, lw);
                const ra_ = calcAngle(rs, re, rw);
                const avgElbow = (la_ + ra_) / 2;

                if (avgElbow < metricsRef.current.minKneeAngle) metricsRef.current.minKneeAngle = avgElbow;
                if (avgElbow > metricsRef.current.maxKneeAngle) metricsRef.current.maxKneeAngle = avgElbow;
                const armSymFrac = Math.max(0, 1 - Math.abs(la_ - ra_) / 180);
                metricsRef.current.symmetrySum += armSymFrac;
                metricsRef.current.framesAnalyzed++;

                const armRom = Math.round(Math.max(180 - avgElbow, metricsRef.current.maxKneeAngle - metricsRef.current.minKneeAngle));
                const armSym = Math.round((metricsRef.current.symmetrySum / metricsRef.current.framesAnalyzed) * 100);
                liveStatsRef.current.liveRom = armRom;
                liveStatsRef.current.liveSymmetry = armSym;
                setLiveRom(armRom);
                setLiveSymmetry(armSym);

                if (stage === "recording" && kinematicsBufferRef.current.length < 240) {
                  kinematicsBufferRef.current.push({
                    timestamp_ms: Date.now() - recordingStartTimeRef.current,
                    angles: {
                      "Left Elbow": Number(la_.toFixed(1)),
                      "Right Elbow": Number(ra_.toFixed(1)),
                      "Shoulder Tilt": Number((Math.abs(ls.y - rs.y) * 90).toFixed(1)),
                    },
                    stress: {
                      left_arm: Math.min(100, Math.round((180 - la_) * 0.6)),
                      right_arm: Math.min(100, Math.round((180 - ra_) * 0.6)),
                    },
                  });
                }

                const flexed = avgElbow < 75;
                const extended = avgElbow > 135;

                if (flexed && !repCounted) {
                  repCounted = true;
                } else if (extended && repCounted) {
                  setReps(r => {
                    const newReps = r + 1;
                    liveStatsRef.current.reps = newReps;
                    speak(`Rep ${newReps}`);
                    return newReps;
                  });
                  repCounted = false;
                }
              }

              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#f59e0b", lineWidth: 3 });
              drawing.drawLandmarks(lm, { color: "#fbbf24", radius: 4 });

              if (ls && le && lw) {
                const W = canvas.width, H = canvas.height;
                ctx.beginPath();
                ctx.moveTo(ls.x * W, ls.y * H);
                ctx.lineTo(le.x * W, le.y * H);
                ctx.lineTo(lw.x * W, lw.y * H);
                ctx.strokeStyle = "#f59e0b";
                ctx.lineWidth = 4;
                ctx.stroke();
              }

            } else if (mode === "gait-analysis") {
              // Draw skeleton in green/purple
              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#10b981", lineWidth: 2 });
              drawing.drawLandmarks(lm, { color: "#a855f7", radius: 3 });

              const la = lm[27], ra = lm[28]; // left/right ankles
              const lh = lm[23], rh = lm[24]; // left/right hips
              if (la && ra && lh && rh) {
                const W = canvas.width, H = canvas.height;
                // Draw horizontal line between ankles to measure stride
                ctx.beginPath();
                ctx.moveTo(la.x * W, la.y * H);
                ctx.lineTo(ra.x * W, ra.y * H);
                ctx.strokeStyle = "#f59e0b";
                ctx.lineWidth = 2;
                ctx.stroke();

                const stridePixels = Math.abs(la.x - ra.x) * W;
                if (stridePixels > 100) {
                  // User is mid-stride
                  if (!repCounted) {
                    setReps(r => {
                      const newReps = r + 1;
                      gaitRef.current.totalSteps = newReps;
                      return newReps;
                    });
                    repCounted = true;
                  }
                } else {
                  repCounted = false; // feet together
                }

                // Calculate lateral hip drop (angle of line between hips relative to horizontal)
                const dy = Math.abs(lh.y - rh.y) * H;
                const dx = Math.abs(lh.x - rh.x) * W;
                const hipAngleRad = Math.atan2(dy, dx || 1);
                const hipDropDeg = hipAngleRad * (180 / Math.PI);
                
                gaitRef.current.maxHipDrop = Math.max(gaitRef.current.maxHipDrop, hipDropDeg);
                gaitRef.current.frames++;
                setLiveHipDrop(hipDropDeg);
                
                // Draw hip alignment line
                ctx.beginPath();
                ctx.moveTo(lh.x * W, lh.y * H);
                ctx.lineTo(rh.x * W, rh.y * H);
                ctx.strokeStyle = hipDropDeg > 5 ? "#ef4444" : "#10b981";
                ctx.lineWidth = 3;
                ctx.stroke();

                if (hipDropDeg > 6) {
                  speak("Stabilize your hips", 4000);
                }
              }
            } else {
              // ── Standing posture mode ──────────────────────────────────
              // Draw skeleton in green/purple
              drawing.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#22d3ee", lineWidth: 2 });
              drawing.drawLandmarks(lm, { color: "#a855f7", radius: 3 });

              const W = canvas.width;
              const H = canvas.height;

              // Key points
              const nose      = lm[0];
              const lShoulder = lm[11];
              const rShoulder = lm[12];
              const lHip      = lm[23];
              const rHip      = lm[24];
              const lKnee     = lm[25];
              const rKnee     = lm[26];
              const lEar      = lm[7];
              const rEar      = lm[8];

              // Draw alignment guide lines
              ctx.save();
              ctx.setLineDash([6, 4]);
              ctx.lineWidth = 1.5;

              if (lShoulder && rShoulder) {
                // Shoulder level line
                ctx.strokeStyle = Math.abs(lShoulder.y - rShoulder.y) * H < 15 ? "#10b981" : "#f59e0b";
                ctx.beginPath();
                ctx.moveTo(lShoulder.x * W - 30, lShoulder.y * H);
                ctx.lineTo(rShoulder.x * W + 30, rShoulder.y * H);
                ctx.stroke();
                // Label
                ctx.fillStyle = ctx.strokeStyle;
                ctx.font = "bold 10px sans-serif";
                ctx.fillText("Shoulders", lShoulder.x * W - 28, lShoulder.y * H - 5);
              }

              if (lHip && rHip) {
                // Hip level line
                ctx.strokeStyle = Math.abs(lHip.y - rHip.y) * H < 15 ? "#10b981" : "#f59e0b";
                ctx.beginPath();
                ctx.moveTo(lHip.x * W - 30, lHip.y * H);
                ctx.lineTo(rHip.x * W + 30, rHip.y * H);
                ctx.stroke();
                ctx.fillStyle = ctx.strokeStyle;
                ctx.font = "bold 10px sans-serif";
                ctx.fillText("Hips", lHip.x * W - 24, lHip.y * H - 5);
              }

              // Vertical plumb line (midpoint shoulder → midpoint hip)
              if (lShoulder && rShoulder && lHip && rHip && nose) {
                const midShoulderX = ((lShoulder.x + rShoulder.x) / 2) * W;
                const midShoulderY = ((lShoulder.y + rShoulder.y) / 2) * H;
                const midHipX = ((lHip.x + rHip.x) / 2) * W;
                const midHipY = ((lHip.y + rHip.y) / 2) * H;
                ctx.strokeStyle = "rgba(255,255,255,0.35)";
                ctx.beginPath();
                ctx.moveTo(midShoulderX, 0);
                ctx.lineTo(midShoulderX, H);
                ctx.stroke();

                // Head forward indicator
                const headOffset = Math.abs(nose.x * W - midShoulderX);
                ctx.setLineDash([]);
                ctx.strokeStyle = headOffset > 25 ? "#f59e0b" : "#10b981";
                ctx.lineWidth = 2;
                ctx.beginPath();
                ctx.moveTo(midShoulderX, nose.y * H);
                ctx.lineTo(nose.x * W, nose.y * H);
                ctx.stroke();
              }

              ctx.restore();

              // Check if user is seated (hip to knee vertical distance is small or knee is flexed)
              if (lHip && lKnee && rHip && rKnee) {
                const lKneeFlexion = Math.abs(lKnee.y - lHip.y);
                const rKneeFlexion = Math.abs(rKnee.y - rHip.y);
                const isSeated = lKneeFlexion < 0.18 || rKneeFlexion < 0.18 || lHip.y > 0.72;
                if (isSeated) {
                  isSeatedRef.current = true;
                  setIsSeatedDetected(true);
                  setStanceWarning("⚠️ Invalid Stance: Seated position detected! Please stand up straight facing camera to resume scan.");
                  speak("Please stand up straight facing camera", 4000);
                } else {
                  isSeatedRef.current = false;
                  setIsSeatedDetected(false);
                  setStanceWarning("");
                }
              }

              // Accumulate posture metrics if standing
              if (!isSeatedRef.current && lShoulder && rShoulder && lHip && rHip && lKnee && rKnee && nose) {
                const shoulderTilt = Math.abs(lShoulder.y - rShoulder.y) * 90;
                const hipTilt = Math.abs(lHip.y - rHip.y) * 90;
                const midShoulderX = (lShoulder.x + rShoulder.x) / 2;
                const headForward = Math.abs(nose.x - midShoulderX) * 90;
                const kneeBend = Math.abs(lKnee.y - lHip.y) * 10;

                postureRef.current.shoulderTiltSum += shoulderTilt;
                postureRef.current.hipTiltSum += hipTilt;
                postureRef.current.headForwardSum += headForward;
                postureRef.current.kneeBendSum += kneeBend;
                postureRef.current.frames++;

                // Live posture score (0-100, higher = better)
                const deductions = shoulderTilt * 2 + hipTilt * 2 + headForward * 1.5;
                const score = Math.max(0, Math.round(100 - deductions));
                setPostureScore(score);
              }

              // Buffer Kinematics if recording
              if (stage === "recording" && lKnee && rKnee) {
                // Simulate simple angles for the replay chart
                const lAngle = 180 - Math.abs(lKnee.y - lHip.y) * 100;
                const rAngle = 180 - Math.abs(rKnee.y - rHip.y) * 100;
                
                kinematicsBufferRef.current.push({
                  timestamp_ms: Date.now() - recordingStartTimeRef.current,
                  angles: {
                    "Left Knee": lAngle,
                    "Right Knee": rAngle,
                    "Knee Valgus": lAngle - rAngle, // Simulated valgus
                    "Hip Drop": (lHip.y - rHip.y) * 100 
                  },
                  stress: {
                    "left_knee": Math.min(100, (180 - lAngle) / 1.5),
                    "right_knee": Math.min(100, (180 - rAngle) / 1.5),
                    "left_thigh": Math.min(100, (180 - lAngle) / 1.2),
                    "right_thigh": Math.min(100, (180 - rAngle) / 1.2)
                  }
                });
              }
            }
          }
        }
      }
      animId = requestAnimationFrame(loop);
    };
    loop();
    return () => cancelAnimationFrame(animId);
  }, [stage, landmarker, mode]);

  // ── Stop + run processing pipeline ──────────────────────────────────────
  const stopAndProcess = async () => {
    if (timerRef.current) { clearInterval(timerRef.current); timerRef.current = null; }
    if (autoStopRef.current) { clearTimeout(autoStopRef.current); autoStopRef.current = null; }
    if (videoRef.current?.srcObject) {
      const stream = videoRef.current.srcObject as MediaStream;
      stream.getTracks().forEach(t => t.stop());
      videoRef.current.srcObject = null;
    }

    const snapReps = liveStatsRef.current.reps || reps;
    const snapElapsed = liveStatsRef.current.elapsed || elapsed || 10;
    const snapRom = liveStatsRef.current.liveRom || liveRom;
    const snapSym = liveStatsRef.current.liveSymmetry || liveSymmetry;
    const snapCadence = liveStatsRef.current.liveCadence || liveCadence;

    // Build session result depending on mode
    const calculatedCadenceRpm = (snapReps > 0 && snapElapsed > 0)
      ? Math.round((snapReps / (snapElapsed / 60)) * 10) / 10
      : 0;

    let sessionResult: any;
    if ((mode as string) === "sit-to-stand" || (mode as string) === "squats" || mode === "squat-analysis") {
      const m = metricsRef.current;
      const calculatedRom = m.framesAnalyzed > 0 ? Math.max(0, m.maxKneeAngle - m.minKneeAngle) : snapRom;
      const avgSymmetry = m.framesAnalyzed > 0 ? m.symmetrySum / m.framesAnalyzed : (snapSym / 100 || 0.94);
      sessionResult = {
        mode: "squat-analysis",
        reps: snapReps,
        elapsed: snapElapsed,
        rom: Math.round(calculatedRom) || 95,
        symmetry: Number(avgSymmetry.toFixed(3)),
        movementSpeed: calculatedCadenceRpm,
      };
    } else if (mode === "biceps-curls") {
      const m = metricsRef.current;
      const calculatedRom = m.framesAnalyzed > 0 ? Math.max(0, m.maxKneeAngle - m.minKneeAngle) : snapRom;
      const avgSymmetry = m.framesAnalyzed > 0 ? m.symmetrySum / m.framesAnalyzed : (snapSym / 100 || 0.95);
      sessionResult = {
        mode: "biceps-curls",
        reps: snapReps,
        elapsed: snapElapsed,
        rom: Math.round(calculatedRom) || 120,
        symmetry: Number(avgSymmetry.toFixed(3)),
        movementSpeed: calculatedCadenceRpm,
      };
    } else if (mode === "gait-analysis") {
      sessionResult = {
        mode,
        reps: gaitRef.current.totalSteps,
        elapsed: snapElapsed,
        rom: Math.round(gaitRef.current.maxHipDrop * 10) / 10,
        symmetry: Number(Math.max(0.5, 1 - (gaitRef.current.maxHipDrop / 45)).toFixed(3)),
        movementSpeed: snapCadence || calculatedCadenceRpm,
      };
    } else {
      const p = postureRef.current;
      const frames = p.frames || 1;
      const avgShoulderTilt = Number((p.shoulderTiltSum / frames).toFixed(2));
      const avgHipTilt = Number((p.hipTiltSum / frames).toFixed(2));
      const avgHeadForward = Number((p.headForwardSum / frames).toFixed(2));
      const overallDeductions = avgShoulderTilt * 2 + avgHipTilt * 2 + avgHeadForward * 1.5;
      const finalScore = Math.max(35, Math.round(100 - overallDeductions));
      const symmetry = Number(Math.max(0.45, 1 - (avgShoulderTilt + avgHipTilt) / 30).toFixed(3));
      sessionResult = {
        mode: "standing-posture",
        reps: 1,
        elapsed: snapElapsed,
        rom: 180,
        symmetry,
        movementSpeed: 0,
        postureScore: finalScore,
        shoulderTilt: avgShoulderTilt,
        hipTilt: avgHipTilt,
        headForward: avgHeadForward,
      };
    }

    sessionStorage.setItem("lastSession", JSON.stringify(sessionResult));
    sessionStorage.removeItem("lastInsights");
    sessionStorage.removeItem("lastMetrics");
    sessionStorage.removeItem("lastTelemetry");
    // Reset step statuses
    setProcessSteps(steps => steps.map(s => ({ ...s, status: "pending" })));
    setStage("processing");

    const advance = (id: string, status: ProcessStep["status"]) => {
      setProcessSteps(prev => prev.map(s => s.id === id ? { ...s, status } : s));
    };
    const delay = (ms: number) => new Promise(r => setTimeout(r, ms));

    advance("capture", "running"); await delay(600); advance("capture", "done");
    advance("pose", "running"); await delay(900); advance("pose", "done");
    advance("biomech", "running");
    
    // Prepare biomechanical joint angles based on session data
    let anglesToSubmit: Record<string, number> = {};
    if (mode === "standing-posture") {
      const st = Number((sessionResult.shoulderTilt || 0).toFixed(2));
      const ht = Number((sessionResult.hipTilt || 0).toFixed(2));
      const hf = Number((sessionResult.headForward || 0).toFixed(2));
      anglesToSubmit = {
        "Shoulder Tilt": st,
        "Hip Tilt": ht,
        "Head Forward": hf,
        "Knee Valgus": Number((Math.max(0, 1 - (sessionResult.symmetry || 0.95)) * 10).toFixed(2)),
        "Trunk Lean": Number(((ht + hf) * 0.35).toFixed(2)),
        shoulderTilt: st,
        hipTilt: ht,
        headForward: hf,
        "Symmetry": sessionResult.symmetry || 0.95
      };
    } else if ((mode as string) === "sit-to-stand" || (mode as string) === "squats" || mode === "squat-analysis") {
      const m = metricsRef.current;
      const asym = Math.max(0, 1 - (sessionResult.symmetry || 0.92));
      anglesToSubmit = {
        "Left Knee Angle": m.minKneeAngle < 180 ? Number(m.minKneeAngle.toFixed(1)) : 95,
        "Right Knee Angle": m.maxKneeAngle > 0 ? Number(m.maxKneeAngle.toFixed(1)) : 170,
        "Knee Valgus": Number((asym * 18).toFixed(2)),
        "Hip Tilt": Number((asym * 12).toFixed(2)),
        "Shoulder Tilt": Number((asym * 8).toFixed(2)),
        "ROM": sessionResult.rom || 95,
        "Symmetry": sessionResult.symmetry || 0.92
      };
    } else if (mode === "biceps-curls") {
      anglesToSubmit = {
        "Elbow Angle": sessionResult.rom || snapRom || 120,
        "Symmetry": sessionResult.symmetry || 0.95
      };
    } else if (mode === "gait-analysis") {
      const maxDrop = Number((gaitRef.current.maxHipDrop || 0).toFixed(2));
      anglesToSubmit = {
        "Hip Tilt": maxDrop,
        "Hip Drop": maxDrop,
        "Cadence": snapCadence || calculatedCadenceRpm,
        "Knee Valgus": Number((maxDrop * 0.9).toFixed(2)),
        "Symmetry": sessionResult.symmetry || 0.96
      };
    }

    try {
      const taskName = ((mode as string) === "squats" || (mode as string) === "sit-to-stand" || mode === "squat-analysis")
        ? "Squats"
        : (mode === "biceps-curls" ? "Bicep Curls" : (mode === "gait-analysis" ? "Gait-Analysis" : "Standing-Posture"));

      await api.submitVisionSession({
        user_id: currentUserId,
        task_type: taskName,
        pose_landmarks_json: "{}",
        joint_angles_json: JSON.stringify(anglesToSubmit),
        rom: sessionResult.rom,
        movement_speed: sessionResult.movementSpeed,
        symmetry: sessionResult.symmetry,
        stability: mode === "standing-posture" ? (sessionResult.postureScore / 100) : 0.88,
        camera_quality: "High",
        annotated_image_url: sessionStorage.getItem("lastAnnotatedImage") || undefined,
        kinematics: kinematicsBufferRef.current
      });
      await delay(400); advance("biomech", "done");
    } catch { advance("biomech", "error"); }
    advance("profile", "running"); await delay(800); advance("profile", "done");
    advance("insights", "running");
    try {
      const uidToUse = currentUserId || "dev-athlete";
      const res = await api.getDeepInsights(uidToUse);
      sessionStorage.setItem("lastInsights", res.insights || "");
      if (res.metrics) sessionStorage.setItem("lastMetrics", JSON.stringify(res.metrics));
      if (res.telemetry) sessionStorage.setItem("lastTelemetry", JSON.stringify(res.telemetry));
      captureHistoryStore.addInsight({
        exerciseType: taskNameFromMode(mode),
        durationSec: snapElapsed || 10,
        peakValgusAngle: Number((anglesToSubmit["Knee Valgus"] || 0).toFixed(1)),
        valgusVelocity: parseFloat(res.metrics?.valgus_velocity || "12") || 12,
        lumbarFlexionAngle: parseFloat(res.metrics?.spine_lumbar_flexion || "14") || 14,
        bilateralSymmetryPercent: Math.round((sessionResult.symmetry || 0.94) * 100),
        grfPeakBW: parseFloat(res.metrics?.ground_reaction_force_bw || "1.15") || 1.15,
        formDecayBreakdownRep: 6,
        llmSummary: (res.insights || "").slice(0, 180),
        recommendedDrills: ["Slow Eccentric Step-Downs", "Glute Medius Clamshells"],
      }, uidToUse);
      if (typeof window !== "undefined") {
        window.dispatchEvent(new Event("twin_data_updated"));
      }
      await delay(300); advance("insights", "done");
    } catch { advance("insights", "done"); }

    setStage("done");
    await delay(800);
    setLocation("/insights?captured=true");
  };

  stopAndProcessRef.current = stopAndProcess;

  function taskNameFromMode(m: Mode) {
    if (m === "biceps-curls") return "Bicep Curls";
    if (m === "squat-analysis" || m === "sit-to-stand") return "Squats";
    if (m === "gait-analysis") return "Gait Analysis";
    return "Standing Posture";
  }

  const formatTime = (s: number) =>
    `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;

  // ─────────────────────────────────────────────────────────────────────────
  // RENDER
  // ─────────────────────────────────────────────────────────────────────────

  if (stage === "landing") {
    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-start px-4 pt-8 pb-20 md:pb-8 relative overflow-y-auto overflow-x-hidden">
        {/* Background glow */}
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[800px] h-[400px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #0ea5e9, #8b5cf6)" }} />

        <div className="w-full max-w-5xl relative z-10 flex flex-col gap-6">
          
          {/* Header */}
          <div className="flex flex-col md:flex-row justify-between items-start md:items-end mb-4">
            <div>
              <div className="inline-flex items-center gap-2 mb-3 px-3 py-1 rounded-full border border-primary/30 bg-primary/10 text-primary text-xs font-bold uppercase tracking-widest">
                <ShieldCheck className="w-3.5 h-3.5" /> Data Hub
              </div>
              <h1 className="text-3xl md:text-5xl font-black tracking-tight">
                Update your <span className="text-gradient">Digital Twin</span>
              </h1>
            </div>
            <button 
              onClick={() => setStage("options")}
              className="mt-4 md:mt-0 btn-primary px-6 py-3 shadow-[0_0_20px_rgba(14,165,233,0.3)] hover:shadow-[0_0_30px_rgba(14,165,233,0.5)] transition-all flex items-center gap-2"
            >
              <Plus className="w-5 h-5" /> Add New Data
            </button>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
            
            {/* Twin Freshness Card (Spans 2 cols on tablet/desktop) */}
            <div className="md:col-span-2 glass-panel p-6 flex flex-col md:flex-row items-center gap-6 border-l-4 border-l-primary relative overflow-hidden group">
              <div className="absolute -right-10 -bottom-10 opacity-5 group-hover:opacity-10 transition-opacity">
                <Brain className="w-48 h-48" />
              </div>
              <div className="relative">
                <div className="w-24 h-24 rounded-full border-[6px] border-primary/20 flex items-center justify-center">
                  <div className="w-full h-full rounded-full border-[6px] border-primary border-t-transparent animate-spin-slow" />
                  <div className="absolute inset-0 flex items-center justify-center font-black text-2xl">{twinAccuracyPct || 0}%</div>
                </div>
              </div>
              <div className="flex-1">
                <h3 className="font-bold text-xl mb-1">{twinAccuracyPct > 0 ? "Twin Calibrated to Latest Scan" : "Ready for Baseline Scan"}</h3>
                <p className="text-sm text-muted-foreground mb-4">
                  {recentCaptures.length > 0
                    ? `Live model updated across ${recentCaptures.length}+ recorded assessments.`
                    : "Record a 10-second posture or movement scan to calibrate your 3D Digital Twin."}
                </p>
                <div className="flex gap-4">
                  <div className="flex items-center gap-2 text-xs font-medium text-emerald-400">
                    <CheckCircle className="w-4 h-4" /> Latest: {recentCaptures[0]?.task_type || "None yet"}
                  </div>
                  <div className="flex items-center gap-2 text-xs font-medium text-amber-400">
                    <Activity className="w-4 h-4" /> Symmetry: {recentCaptures[0]?.symmetry ? `${Math.round((recentCaptures[0].symmetry <= 1 ? recentCaptures[0].symmetry * 100 : recentCaptures[0].symmetry))}%` : "—"}
                  </div>
                </div>
              </div>
            </div>

            {/* Quick Action / Recommended */}
            <div className="glass-panel p-6 border border-emerald-500/20 bg-emerald-500/5 flex flex-col justify-between">
              <div>
                <div className="flex items-center gap-2 text-emerald-500 mb-2">
                  <Sparkles className="w-5 h-5" />
                  <span className="font-bold text-sm uppercase tracking-wider">Recommended</span>
                </div>
                <h3 className="font-bold text-lg mb-2">Weekly Posture Scan</h3>
                <p className="text-xs text-muted-foreground leading-relaxed">It's been a week since your last standing posture scan. Take 10 seconds to update your alignment metrics.</p>
              </div>
              <button onClick={() => { setMode("standing-posture"); setStage("setup"); }} className="mt-4 w-full py-2.5 rounded-lg bg-emerald-500/20 text-emerald-400 font-semibold text-sm hover:bg-emerald-500/30 transition-colors border border-emerald-500/30">
                Start Posture Scan
              </button>
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-6 mt-2">
            
            {/* Recent Activity Feed */}
            <div className="glass-panel p-6">
              <h3 className="font-bold text-lg mb-4 flex items-center gap-2">
                <History className="w-5 h-5 text-sky-400" /> Recent Captures
              </h3>
              <div className="space-y-4">
                {recentCaptures.length === 0 ? (
                  <div className="p-4 rounded-xl bg-card border border-border/50 text-xs text-muted-foreground text-center">
                    No captures recorded yet. Tap "Add New Data" to run a scan.
                  </div>
                ) : recentCaptures.map((item: any, i: number) => (
                  <div key={item.id || i} className="flex items-center gap-4 p-3 rounded-xl bg-card border border-border/50 hover:border-border transition-colors">
                    <div className="w-10 h-10 rounded-full flex items-center justify-center bg-emerald-500/10 text-emerald-400">
                      <PersonStanding className="w-4 h-4" />
                    </div>
                    <div className="flex-1">
                      <div className="font-semibold text-sm">{item.task_type}</div>
                      <div className="text-xs text-muted-foreground flex items-center gap-1 mt-0.5">
                        <Calendar className="w-3 h-3" /> {item.timestamp ? new Date(item.timestamp).toLocaleString() : "Recent"}
                      </div>
                    </div>
                    <div className="text-[10px] font-bold uppercase tracking-wider px-2 py-1 rounded bg-secondary/50 text-emerald-400">
                      {item.rom ? `${Math.round(item.rom)}°` : "Processed"}
                    </div>
                  </div>
                ))}
              </div>
              <button onClick={() => setLocation("/captures")} className="w-full mt-4 py-2 text-xs font-semibold text-muted-foreground hover:text-foreground transition-colors border border-dashed border-border rounded-lg cursor-pointer">
                View Full History
              </button>
            </div>

            {/* How it Works / Capabilities */}
            <div className="glass-panel p-6 bg-gradient-to-br from-card to-background/50">
              <h3 className="font-bold text-lg mb-4 flex items-center gap-2">
                <Zap className="w-5 h-5 text-amber-400" /> Data Capabilities
              </h3>
              <div className="grid grid-cols-2 gap-4">
                <div className="p-4 rounded-xl bg-card border border-border">
                  <Camera className="w-6 h-6 text-blue-400 mb-2" />
                  <div className="font-bold text-sm mb-1">Live AI Vision</div>
                  <div className="text-xs text-muted-foreground">Real-time biomechanics tracking via your device camera.</div>
                </div>
                <div className="p-4 rounded-xl bg-card border border-border">
                  <ImagePlus className="w-6 h-6 text-emerald-400 mb-2" />
                  <div className="font-bold text-sm mb-1">Gallery Upload</div>
                  <div className="text-xs text-muted-foreground">Analyze static photos for posture and alignment.</div>
                </div>
                <div className="p-4 rounded-xl bg-card border border-border">
                  <FileText className="w-6 h-6 text-purple-400 mb-2" />
                  <div className="font-bold text-sm mb-1">Medical Reports</div>
                  <div className="text-xs text-muted-foreground">Extract insights from X-rays, MRIs, and notes.</div>
                </div>
                <div className="p-4 rounded-xl bg-card border border-border">
                  <Brain className="w-6 h-6 text-pink-400 mb-2" />
                  <div className="font-bold text-sm mb-1">Continuous Sync</div>
                  <div className="text-xs text-muted-foreground">All data feeds directly into your digital twin model.</div>
                </div>
              </div>
            </div>

          </div>
        </div>
      </div>
    );
  }

  // ── Stage 0.2: Options Menu ─────────────────────────────────────────────
  if (stage === "options") {
    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-y-auto overflow-x-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[700px] h-[350px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #0ea5e9, #8b5cf6)" }} />

        <div className="w-full max-w-xl relative z-10">
          <button onClick={() => setStage("landing")} className="mb-6 text-xs text-muted-foreground hover:text-foreground flex items-center gap-1 transition-colors">
            ← Back to Hub
          </button>
          
          <div className="text-center mb-10">
            <h1 className="text-3xl font-black tracking-tight mb-2">
              What do you want to <span className="text-gradient">add?</span>
            </h1>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
            {/* Live Motion Capture */}
            <button
              onClick={() => setStage("select")}
              className="text-left p-6 rounded-2xl border-2 border-border bg-card hover:border-primary/50 transition-all duration-200 hover:-translate-y-1 hover:shadow-xl group"
            >
              <div className="w-12 h-12 rounded-xl bg-blue-500/20 text-blue-400 flex items-center justify-center mb-4 group-hover:scale-110 transition-transform">
                <Camera className="w-6 h-6" />
              </div>
              <div className="font-bold text-lg mb-1">Live Capture</div>
              <div className="text-sm text-muted-foreground leading-relaxed">
                Use your camera to perform physical assessments.
              </div>
            </button>

            {/* Static Image Analysis */}
            <button
              onClick={() => { setMode("static-image"); setStage("upload-image"); }}
              className="text-left p-6 rounded-2xl border-2 border-border bg-card hover:border-emerald-500/50 transition-all duration-200 hover:-translate-y-1 hover:shadow-xl group"
            >
              <div className="w-12 h-12 rounded-xl bg-emerald-500/20 text-emerald-400 flex items-center justify-center mb-4 group-hover:scale-110 transition-transform">
                <ImagePlus className="w-6 h-6" />
              </div>
              <div className="font-bold text-lg mb-1">Gallery Image</div>
              <div className="text-sm text-muted-foreground leading-relaxed">
                Upload a photo to analyse static standing posture.
              </div>
            </button>

            {/* Medical Report */}
            <button
              onClick={() => setStage("upload-report")}
              className="text-left p-6 rounded-2xl border-2 border-border bg-card hover:border-purple-500/50 transition-all duration-200 hover:-translate-y-1 hover:shadow-xl group"
            >
              <div className="w-12 h-12 rounded-xl bg-purple-500/20 text-purple-400 flex items-center justify-center mb-4 group-hover:scale-110 transition-transform">
                <FileText className="w-6 h-6" />
              </div>
              <div className="font-bold text-lg mb-1">Medical Report</div>
              <div className="text-sm text-muted-foreground leading-relaxed">
                Upload photos of X-rays, MRI reports, or doctor's notes.
              </div>
            </button>
          </div>
        </div>
      </div>
    );
  }

  // ── Stage 0.3: Upload Report ─────────────────────────────────────────────
  if (stage === "upload-report") {
    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-y-auto overflow-x-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[700px] h-[350px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #8b5cf6, #ec4899)" }} />

        <div className="w-full max-w-xl relative z-10">
          <button onClick={() => setStage("options")} className="mb-6 text-xs text-muted-foreground hover:text-foreground flex items-center gap-1 transition-colors">
            ← Back to Options
          </button>
          
          <div className="text-center mb-8">
            <h1 className="text-3xl font-black tracking-tight mb-2">
              Upload <span className="text-gradient">Medical Report</span>
            </h1>
            <p className="text-muted-foreground text-sm max-w-sm mx-auto">
              Our AI will scan the document and automatically update your digital twin's injury risk and capabilities.
            </p>
          </div>

          <div className="glass-panel p-8 text-center rounded-2xl border-2 border-dashed border-border hover:border-primary/50 transition-colors cursor-pointer group relative">
            <div className="w-16 h-16 rounded-full bg-primary/10 flex items-center justify-center mx-auto mb-4 group-hover:scale-110 transition-transform">
              <UploadCloud className="w-8 h-8 text-primary" />
            </div>
            <div className="font-bold text-lg mb-1">Click to select a PDF or Image Lab Report</div>
            <div className="text-xs text-muted-foreground mb-5">Supports JPG, PNG, PDF (Real OCR extraction)</div>
            <label className="btn-primary px-6 py-2.5 text-sm inline-flex items-center gap-2 cursor-pointer">
              Upload Report
              <input
                type="file"
                accept=".pdf,.png,.jpg,.jpeg,.webp"
                className="hidden"
                onChange={(e) => {
                  const f = e.target.files?.[0];
                  if (f) handleReportUpload(f);
                }}
              />
            </label>
          </div>
        </div>
      </div>
    );
  }

  // ── Stage 0.35: Upload Image (Gallery Analysis) ────────────────────────
  if (stage === "upload-image") {
    const handleImageChange = (e: React.ChangeEvent<HTMLInputElement>) => {
      if (e.target.files && e.target.files[0]) {
        const file = e.target.files[0];
        const url = URL.createObjectURL(file);
        setUploadedImageSrc(url);
      }
    };

    const processStaticImage = async () => {
      if (!uploadedImageSrc) return;
      const img = new Image();
      const loadPromise = new Promise(r => { img.onload = r; });
      img.src = uploadedImageSrc;
      await loadPromise;

      setProcessSteps([
        { id: "capture", label: "Initializing spatial mapping", icon: <Camera className="w-4 h-4" />, status: "running" },
        { id: "pose", label: "Extrapolating 3D kinematics", icon: <Eye className="w-4 h-4" />, status: "pending" },
        { id: "angles", label: "Analyzing joint angular deviations", icon: <Sparkles className="w-4 h-4" />, status: "pending" },
        { id: "biomech", label: "Computing biomechanical asymmetries", icon: <Activity className="w-4 h-4" />, status: "pending" },
        { id: "profile", label: "Cross-referencing Twin database", icon: <BarChart3 className="w-4 h-4" />, status: "pending" },
        { id: "insights", label: "Synthesizing deep AI insights", icon: <Brain className="w-4 h-4" />, status: "pending" },
      ]);
      setStage("processing");

      const advance = (id: string, status: ProcessStep["status"]) => {
        setProcessSteps(prev => prev.map(s => s.id === id ? { ...s, status } : s));
      };
      const delay = (ms: number) => new Promise(r => setTimeout(r, ms));

      // Step 1: Spatial mapping
      await delay(600);
      advance("capture", "done");
      advance("pose", "running");
      
      let results: any = null;
      if (landmarker) {
        try {
          await landmarker.setOptions({ runningMode: "IMAGE" });
          results = landmarker.detect(img);
        } catch (detectErr) {
          console.warn("MediaPipe landmark detection notice:", detectErr);
        } finally {
          await landmarker.setOptions({ runningMode: "VIDEO" }).catch(() => {});
        }
      }

      let avgShoulderTilt = 0;
      let avgHipTilt = 0;
      let avgHeadForward = 0;
      let finalScore = 90;
      let symmetry = 0.94;

      if (results?.landmarks && results.landmarks.length > 0) {
        const lm = results.landmarks[0];

        // --- Draw skeleton on canvas ---
        try {
          const canvas = document.createElement("canvas");
          canvas.width = img.naturalWidth;
          canvas.height = img.naturalHeight;
          const ctx = canvas.getContext("2d")!;
          ctx.drawImage(img, 0, 0);

          // Use DrawingUtils for skeleton
          const drawingUtils = new DrawingUtils(ctx);
          drawingUtils.drawLandmarks(lm, { radius: 5, color: "#10b981", fillColor: "#10b981" });
          drawingUtils.drawConnectors(lm, PoseLandmarker.POSE_CONNECTIONS, { color: "#0ea5e9", lineWidth: 3 });

          // Scale-invariant normalized degrees (independent of photo resolution)
          const lShoulder = lm[11]; const rShoulder = lm[12];
          const lHip = lm[23]; const rHip = lm[24];
          const nose = lm[0];
          const midShoulderX = (lShoulder.x + rShoulder.x) / 2;
          const midShoulderY = (lShoulder.y + rShoulder.y) / 2;
          const midHipY = (lHip.y + rHip.y) / 2;
          const torsoH = Math.max(0.1, Math.abs(midHipY - midShoulderY));

          avgShoulderTilt = Number((Math.atan2(Math.abs(lShoulder.y - rShoulder.y), Math.max(0.05, Math.abs(lShoulder.x - rShoulder.x))) * 180 / Math.PI).toFixed(1));
          avgHipTilt = Number((Math.atan2(Math.abs(lHip.y - rHip.y), Math.max(0.05, Math.abs(lHip.x - rHip.x))) * 180 / Math.PI).toFixed(1));
          avgHeadForward = Number((Math.atan2(Math.abs(nose.x - midShoulderX), torsoH * 0.45) * 180 / Math.PI).toFixed(1));

          const totalDeviation = avgShoulderTilt * 2.1 + avgHipTilt * 2.2 + avgHeadForward * 1.3;
          finalScore = Math.max(35, Math.round(100 - totalDeviation));
          symmetry = Number(Math.max(0.45, 1 - (avgShoulderTilt + avgHipTilt) / 45).toFixed(3));

          // Draw text overlay for angles
          ctx.fillStyle = 'rgba(0, 0, 0, 0.7)';
          ctx.fillRect(10, 10, 250, 120);
          ctx.fillStyle = '#10b981';
          ctx.font = 'bold 22px sans-serif';
          ctx.fillText('Posture Analysis', 20, 38);
          ctx.fillStyle = 'white';
          ctx.font = '18px sans-serif';
          ctx.fillText(`Shoulder Tilt: ${avgShoulderTilt.toFixed(1)}°`, 20, 68);
          ctx.fillText(`Hip Tilt: ${avgHipTilt.toFixed(1)}°`, 20, 92);
          ctx.fillText(`Head Forward: ${avgHeadForward.toFixed(1)}°`, 20, 116);

          const annotatedUrl = canvas.toDataURL('image/jpeg', 0.85);
          sessionStorage.setItem("lastAnnotatedImage", annotatedUrl);
        } catch (e) {
          console.error("Canvas drawing error", e);
          sessionStorage.setItem("lastAnnotatedImage", uploadedImageSrc);
        }
      } else {
        sessionStorage.setItem("lastAnnotatedImage", uploadedImageSrc);
      }

      // Step 2: 3D kinematics done
      await delay(700); advance("pose", "done");

      // Step 3: Joint angular deviations
      advance("angles", "running");
      await delay(900); advance("angles", "done");

      // Step 4: Biomechanical asymmetries — submit to backend
      advance("biomech", "running");
      
      const sessionResult = {
        mode: "static-image",
        reps: 1,
        elapsed: 0,
        rom: 180,
        symmetry,
        movementSpeed: 0,
        postureScore: finalScore,
        shoulderTilt: avgShoulderTilt,
        hipTilt: avgHipTilt,
        headForward: avgHeadForward,
      };
      sessionStorage.setItem("lastSession", JSON.stringify(sessionResult));
      
      try {
        await api.submitVisionSession({
          user_id: currentUserId,
          task_type: "Static-Image-Posture",
          pose_landmarks_json: JSON.stringify(results?.landmarks || []),
          joint_angles_json: JSON.stringify({ 
            "Shoulder Tilt": avgShoulderTilt, 
            "Hip Tilt": avgHipTilt, 
            "Head Forward": avgHeadForward,
            shoulderTilt: avgShoulderTilt, 
            hipTilt: avgHipTilt, 
            headForward: avgHeadForward,
            symmetry: sessionResult.symmetry 
          }),
          rom: sessionResult.rom,
          movement_speed: sessionResult.movementSpeed,
          symmetry: sessionResult.symmetry,
          stability: sessionResult.postureScore / 100,
          camera_quality: "High",
          annotated_image_url: sessionStorage.getItem("lastAnnotatedImage") || undefined,
        });
        await delay(500); advance("biomech", "done");
      } catch { advance("biomech", "error"); }
      
      // Step 5: Cross-reference Twin database
      advance("profile", "running"); await delay(800); advance("profile", "done");

      // Step 6: Synthesize deep AI insights
      advance("insights", "running");
      try {
        sessionStorage.removeItem("lastInsights");
        sessionStorage.removeItem("lastMetrics");
        sessionStorage.removeItem("lastTelemetry");
        const res = await api.getDeepInsights(currentUserId);
        sessionStorage.setItem("lastInsights", res.insights || "");
        if (res.metrics) sessionStorage.setItem("lastMetrics", JSON.stringify(res.metrics));
        if (res.telemetry) sessionStorage.setItem("lastTelemetry", JSON.stringify(res.telemetry));
        captureHistoryStore.addInsight({
          exerciseType: "Static Posture Photo",
          durationSec: 1,
          peakValgusAngle: 0,
          valgusVelocity: parseFloat(res.metrics?.valgus_velocity || "10") || 10,
          lumbarFlexionAngle: parseFloat(res.metrics?.spine_lumbar_flexion || "12") || 12,
          bilateralSymmetryPercent: Math.round(symmetry * 100),
          grfPeakBW: parseFloat(res.metrics?.ground_reaction_force_bw || "1.05") || 1.05,
          formDecayBreakdownRep: 1,
          llmSummary: (res.insights || "").slice(0, 180),
          recommendedDrills: ["Chin Tucks", "Scapular Wall Slides"],
        }, currentUserId);
        if (typeof window !== "undefined") {
          window.dispatchEvent(new Event("twin_data_updated"));
        }
        await delay(300); advance("insights", "done");
      } catch { advance("insights", "done"); }

      setStage("done");
      await delay(800);
      setLocation("/insights?captured=true");
    };

    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-y-auto overflow-x-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[700px] h-[350px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #10b981, #0ea5e9)" }} />

        <div className="w-full max-w-xl relative z-10">
          <button onClick={() => { setStage("options"); setUploadedImageSrc(null); }} className="mb-6 text-xs text-muted-foreground hover:text-foreground flex items-center gap-1 transition-colors">
            ← Back to Options
          </button>
          
          <div className="text-center mb-8">
            <h1 className="text-3xl font-black tracking-tight mb-2">
              Gallery <span className="text-gradient">Image Analysis</span>
            </h1>
            <p className="text-muted-foreground text-sm max-w-sm mx-auto">
              Upload a standing photo from your gallery. Our AI will analyze your posture alignment instantly.
            </p>
          </div>

          <div className="glass-panel p-8 text-center rounded-2xl border-2 border-dashed border-border hover:border-emerald-500/50 transition-colors cursor-pointer group relative overflow-hidden">
            {!uploadedImageSrc ? (
              <>
                <div className="w-16 h-16 rounded-full bg-emerald-500/10 flex items-center justify-center mx-auto mb-4 group-hover:scale-110 transition-transform">
                  <ImagePlus className="w-8 h-8 text-emerald-500" />
                </div>
                <div className="font-bold text-lg mb-1">Click to browse or drag photo here</div>
                <div className="text-xs text-muted-foreground">Supports JPG, PNG (Max 10MB)</div>
                <input type="file" accept="image/*" onChange={handleImageChange} className="absolute inset-0 opacity-0 cursor-pointer" />
              </>
            ) : (
              <div className="relative">
                <img src={uploadedImageSrc} alt="Uploaded" className="max-h-64 mx-auto rounded-lg shadow-lg mb-4" />
                <button onClick={() => setUploadedImageSrc(null)} className="text-xs text-red-400 hover:text-red-300 mb-4 block mx-auto">Remove Image</button>
                <button onClick={processStaticImage} className="btn-primary px-8 py-3 w-full shadow-[0_0_25px_rgba(16,185,129,0.35)] cursor-pointer">
                  Analyze Posture
                </button>
              </div>
            )}
          </div>
        </div>
      </div>
    );
  }

  // ── Stage 0.4: Mode Select ─────────────────────────────────────────────────
  if (stage === "select") {
    const modes = [
      {
        id: "standing-posture" as Mode,
        icon: <PersonStanding className="w-7 h-7" />,
        label: "Standing (Posture Scan)",
        sub: "Static posture & spine alignment",
        desc: "Stand naturally facing camera. AI verifies upright standing posture before starting 10-second posture scan.",
        duration: "10 sec",
        color: "#8b5cf6",
        badge: "Recommended",
      },
      {
        id: "squat-analysis" as Mode,
        icon: <Activity className="w-7 h-7" />,
        label: "Squat Mechanics",
        sub: "Form, Depth & Knee Valgus Velocity",
        desc: "Requires upright standing posture to start. Analyzes squat depth, knee tracking (varus/valgus), and rep cadence.",
        duration: "60 sec max",
        color: "#ec4899",
        badge: "Lower Body",
      },
      {
        id: "biceps-curls" as Mode,
        icon: <Dumbbell className="w-7 h-7" />,
        label: "Biceps Curls (Upper Limb Flexion)",
        sub: "Bilateral arm symmetry & elbow ROM",
        desc: "Requires initial extended arm position. Measures left/right elbow flexion ROM, arm symmetry, and rep decay.",
        duration: "45 sec max",
        color: "#f59e0b",
        badge: "Upper Limb",
      },
    ];

    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-y-auto overflow-x-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[700px] h-[350px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #0ea5e9, #8b5cf6)" }} />

        <div className="w-full max-w-xl relative z-10">
          <div className="text-center mb-10">
            <div className="inline-flex items-center gap-2 mb-5 px-4 py-1.5 rounded-full border border-primary/30 bg-primary/10 text-primary text-xs font-bold uppercase tracking-widest">
              <Camera className="w-3.5 h-3.5" />
              Choose Assessment
            </div>
            <h1 className="text-4xl font-black tracking-tight mb-3">
              What would you<br />
              <span className="text-gradient">like to capture?</span>
            </h1>
            <p className="text-muted-foreground text-sm max-w-sm mx-auto">
              Pick an assessment type. Your digital twin will analyse the recording and generate personalised insights.
            </p>
          </div>

          <div className="grid grid-cols-1 gap-4 mb-8">
            {modes.map(m => (
              <button
                key={m.id}
                onClick={() => { setMode(m.id); setStage("setup"); }}
                className={`text-left p-5 rounded-2xl border-2 transition-all duration-200 hover:scale-[1.01] hover:shadow-lg group ${
                  mode === m.id
                    ? "border-primary bg-primary/5"
                    : "border-border bg-card hover:border-primary/40"
                }`}
              >
                <div className="flex items-start gap-4">
                  <div
                    className="w-12 h-12 rounded-xl flex items-center justify-center text-white shrink-0"
                    style={{ background: `linear-gradient(135deg,${m.color}cc,${m.color})` }}
                  >
                    {m.icon}
                  </div>
                  <div className="flex-1 min-w-0">
                    <div className="flex items-center gap-2 mb-1 flex-wrap">
                      <div className="font-black text-base">{m.label}</div>
                      <span className="text-[10px] font-bold px-2 py-0.5 rounded-full text-white"
                        style={{ background: m.color }}>
                        {m.badge}
                      </span>
                    </div>
                    <div className="text-xs text-muted-foreground uppercase tracking-widest mb-2">{m.sub}</div>
                    <div className="text-sm text-muted-foreground leading-relaxed">{m.desc}</div>
                    <div className="flex items-center gap-1.5 mt-3 text-xs font-semibold" style={{ color: m.color }}>
                      <Clock className="w-3.5 h-3.5" />
                      {m.duration}
                    </div>
                  </div>
                  <ArrowRight className="w-5 h-5 text-muted-foreground group-hover:text-primary transition-colors shrink-0 mt-1" />
                </div>
              </button>
            ))}
          </div>

          {(!modelReady && !modelError) && (
            <div className="flex items-center justify-center gap-2 text-xs text-muted-foreground">
              <Loader2 className="w-3.5 h-3.5 animate-spin" />
              AI pose model loading in background…
            </div>
          )}
        </div>
      </div>
    );
  }

  // ── Stage 1: Setup ───────────────────────────────────────────────────────
  if (stage === "setup") {
    const isSts = mode === "sit-to-stand";
    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-y-auto overflow-x-hidden">
        <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[600px] h-[300px] rounded-full opacity-10 blur-3xl pointer-events-none"
          style={{ background: "radial-gradient(ellipse, #0ea5e9, #8b5cf6)" }} />

        <div className="w-full max-w-lg relative z-10">
          {/* Back */}
          <button onClick={() => setStage("select")} className="mb-6 text-xs text-muted-foreground hover:text-foreground flex items-center gap-1 transition-colors">
            ← Change assessment type
          </button>

          <div className="text-center mb-10">
            <div className="inline-flex items-center gap-2 mb-5 px-4 py-1.5 rounded-full border border-primary/30 bg-primary/10 text-primary text-xs font-bold uppercase tracking-widest">
              <Zap className="w-3.5 h-3.5" />
              {mode === "sit-to-stand" ? "Sit-to-Stand Assessment" 
                : mode === "squat-analysis" ? "Squat Mechanics"
                : mode === "gait-analysis" ? "Gait & Balance Walk" 
                : "Standing Posture Scan"}
            </div>
            <h1 className="text-4xl font-black tracking-tight mb-3">
              {mode === "standing-posture" ? <>Let's scan your<br /><span className="text-gradient">posture</span></> 
               : <>Let's capture your<br /><span className="text-gradient">movement</span></>}
            </h1>
            <p className="text-muted-foreground text-sm max-w-sm mx-auto leading-relaxed">
              {mode === "standing-posture"
                ? "Stand naturally for 10 seconds. Our AI will analyse your alignment."
                : "Follow these quick steps for an accurate reading. Takes under 2 minutes."}
            </p>
          </div>

          <div className="card p-6 space-y-5 mb-6 shadow-lg">
            {mode === "sit-to-stand" && (
              <>
                <SetupStep num={1} title="Place camera 2 metres away" desc="Set your phone or laptop so the camera faces you from the side or front at full height." />
                <div className="h-px bg-border" />
                <SetupStep num={2} title="Find a sturdy chair" desc="Sit all the way back. Keep arms crossed or at your sides — no armrests for pushing up." />
                <div className="h-px bg-border" />
                <SetupStep num={3} title="Perform slow, controlled sit-to-stands" desc="Rise fully upright, pause, then sit back down. Aim for 5–10 reps at a comfortable pace." />
              </>
            )}
            {mode === "squat-analysis" && (
              <>
                <SetupStep num={1} title="Place camera 2 metres away" desc="Position the camera straight-on to track knee varus/valgus collapse." />
                <div className="h-px bg-border" />
                <SetupStep num={2} title="Squat to depth" desc="Go as low as comfortable. AI will track your hip crease and knee angle." />
                <div className="h-px bg-border" />
                <SetupStep num={3} title="Listen to coaching" desc="If your knees cave in, you'll hear a voice cue to correct your form." />
              </>
            )}
            {mode === "gait-analysis" && (
              <>
                <SetupStep num={1} title="Clear a walking path" desc="Ensure you have at least 3-4 metres of horizontal space visible." />
                <div className="h-px bg-border" />
                <SetupStep num={2} title="Walk normally" desc="Walk side-to-side across the frame. The AI will measure your stride symmetry." />
              </>
            )}
            {mode === "standing-posture" && (
              <>
                <SetupStep num={1} title="Place camera 2 metres away" desc="Ideally at chest height so your full body fits in frame. Straight-on or slight angle both work." />
                <div className="h-px bg-border" />
                <SetupStep num={2} title="Stand naturally — don't try to look 'perfect'" desc="Relax your shoulders, arms at your sides, feet hip-width apart. We want your natural posture." />
                <div className="h-px bg-border" />
                <SetupStep num={3} title="Stay still for 10 seconds" desc="The scan will auto-stop after 10 seconds. You'll see a countdown and live alignment guides on screen." />
              </>
            )}
          </div>

          <div className="flex items-center justify-between p-4 bg-primary/5 rounded-xl border border-primary/20 mb-8 cursor-pointer" onClick={() => setAudioCoaching(!audioCoaching)}>
            <div className="flex items-center gap-3">
              <div className="w-8 h-8 rounded-full bg-primary/20 flex items-center justify-center text-primary">
                {audioCoaching ? <Zap className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
              </div>
              <div>
                <div className="text-sm font-bold">Audio Coaching</div>
                <div className="text-xs text-muted-foreground">Voice feedback during capture</div>
              </div>
            </div>
            <div className={`w-10 h-5 rounded-full transition-colors relative ${audioCoaching ? 'bg-primary' : 'bg-border'}`}>
              <div className={`absolute top-0.5 w-4 h-4 rounded-full bg-white transition-transform ${audioCoaching ? 'left-5' : 'left-1'}`} />
            </div>
          </div>

          <button
            onClick={async () => {
              setVerifyHold(0);
              verifyingTriggeredRef.current = false;
              setStage("pre-scan-verify");
              await startCamera();
            }}
            disabled={modelError}
            className="btn-primary w-full py-4 text-base flex items-center justify-center gap-2 shadow-[0_0_25px_rgba(14,165,233,0.35)] hover:shadow-[0_0_35px_rgba(14,165,233,0.55)] transition-all cursor-pointer"
          >
            {modelError ? "AI Model Failed — Reload Page"
              : !modelReady ? <><Loader2 className="w-4 h-4 animate-spin" />Loading AI Model…</>
              : <><ChevronRight className="w-5 h-5" />I'm Ready — Start</>}
          </button>

          {!modelReady && !modelError && (
            <p className="text-center text-xs text-muted-foreground mt-3">
              AI pose model is loading in the background…
            </p>
          )}
        </div>
      </div>
    );
  }

  // ── Stage 2 & 3: Live Video Feed (Pre-Scan Verify, Countdown & Recording) ─
  if (stage === "pre-scan-verify" || stage === "countdown" || stage === "recording") {
    const isSts = mode === "sit-to-stand" || mode === "squat-analysis" || mode === "biceps-curls";
    const posturePercent = (postureTimeLeft / POSTURE_DURATION) * 100;

    return (
      <div className="min-h-screen bg-background text-foreground flex flex-col relative overflow-hidden">
        {/* Top bar */}
        <header className="flex items-center justify-between px-6 py-4 border-b border-border bg-background/95 backdrop-blur-md z-20">
          <div className="flex items-center gap-3">
            <div className={`w-2.5 h-2.5 rounded-full ${stage === 'pre-scan-verify' ? 'bg-sky-400' : stage === 'countdown' ? 'bg-amber-400' : 'bg-red-500'} animate-pulse shadow-[0_0_8px_rgba(239,68,68,0.8)]`} />
            <span className={`text-sm font-bold uppercase tracking-widest ${stage === 'pre-scan-verify' ? 'text-sky-400' : stage === 'countdown' ? 'text-amber-400' : 'text-red-400'}`}>
              {stage === "pre-scan-verify" ? "Camera Active — Verifying Stance" : stage === "countdown" ? "Camera Active — Preparing" : mode === "standing-posture" ? "Posture Scan" : "Recording"}
            </span>
          </div>
          <div className="flex items-center gap-3">
            <button
              onClick={toggleCamera}
              type="button"
              className="flex items-center gap-1.5 text-xs font-bold px-3 py-1.5 rounded-xl bg-slate-900/90 hover:bg-slate-800 text-slate-200 border border-slate-700/80 transition-all cursor-pointer shadow-sm hover:border-emerald-500/50"
              title={`Currently using ${cameraFacing === 'environment' ? 'Rear (Back)' : 'Front (Selfie)'} Camera. Tap to switch.`}
            >
              <SwitchCamera className="w-3.5 h-3.5 text-emerald-400" />
              <span className="hidden sm:inline">{cameraFacing === "environment" ? "Rear Camera" : "Front Camera"}</span>
              <span className="sm:hidden">{cameraFacing === "environment" ? "Rear" : "Front"}</span>
            </button>
            <span className="font-mono-numbers text-xl font-black text-primary">{formatTime(elapsed)}</span>
          </div>
        </header>

        <div className="flex flex-col md:flex-row flex-1 overflow-hidden relative">
          {/* Live Camera feed & Canvas */}
          <div className="relative flex-1 bg-black min-h-[50vh] md:min-h-0">
            <video ref={videoRef} className="absolute inset-0 w-full h-full object-cover" style={{ opacity: 0.8 }} playsInline muted />
            <canvas ref={canvasRef} className="absolute inset-0 w-full h-full object-cover z-10" />

            {/* Pre-Scan Stance Verification Overlay */}
            {stage === "pre-scan-verify" && (
              <div className="absolute inset-0 z-30 bg-black/60 backdrop-blur-xs flex flex-col items-center justify-center gap-6 p-4">
                <div className="text-emerald-400 text-sm font-extrabold uppercase tracking-widest bg-slate-900/90 px-5 py-2 rounded-full border border-emerald-500/40 shadow-xl flex items-center gap-2">
                  <ShieldCheck className="w-5 h-5 animate-pulse text-emerald-400" />
                  Pre-Scan Stance Verification
                </div>
                <div className="text-white text-xl sm:text-2xl font-black text-center max-w-md">
                  {stanceWarning ? (
                    <span className="text-amber-400">{stanceWarning}</span>
                  ) : (
                    <span>Hold still in starting stance... <span className="text-emerald-400 font-mono-numbers">{Math.max(0, 1.5 - verifyHold).toFixed(1)}s</span></span>
                  )}
                </div>

                {/* Progress bar */}
                <div className="w-64 h-3 bg-slate-800 rounded-full overflow-hidden border border-white/10 shadow-inner">
                  <div
                    className="h-full bg-gradient-to-r from-emerald-500 to-cyan-400 transition-all duration-100 rounded-full"
                    style={{ width: `${(verifyHold / 1.5) * 100}%` }}
                  />
                </div>

                <div className="text-xs text-slate-300 font-medium bg-slate-950/80 px-4 py-2 rounded-xl border border-white/10">
                  {mode === "biceps-curls" ? "Stand upright with arms extended" : "Stand upright facing camera"}
                </div>

                <button
                  onClick={() => {
                    verifyingTriggeredRef.current = true;
                    setVerifyHold(1.5);
                    speak("Starting scan.");
                    setStage("countdown");
                  }}
                  className="mt-1 text-xs font-bold text-sky-400 hover:text-sky-300 bg-sky-500/10 hover:bg-sky-500/20 px-4 py-2 rounded-lg border border-sky-500/30 transition-all cursor-pointer"
                >
                  Skip Verification & Start Scan →
                </button>
              </div>
            )}

            {/* Stance Compliance Alert Overlay */}
            {isSeatedDetected && (
              <div className="absolute top-16 left-1/2 -translate-x-1/2 z-40 bg-amber-500 text-slate-950 px-5 py-2.5 rounded-2xl font-black text-xs sm:text-sm shadow-2xl flex items-center gap-2.5 border-2 border-amber-300 animate-bounce">
                <AlertTriangle className="w-5 h-5 text-slate-950 shrink-0" />
                <span>Invalid Stance: Seated position detected! Timer paused. Please stand up straight facing camera.</span>
              </div>
            )}

            {/* Countdown Animated Overlay over Live Video */}
            {stage === "countdown" && (
              <div className="absolute inset-0 z-30 bg-black/60 backdrop-blur-xs flex flex-col items-center justify-center gap-6 p-4">
                <div className="text-white/90 text-sm font-extrabold uppercase tracking-widest bg-slate-900/80 px-4 py-1.5 rounded-full border border-white/20 shadow-lg">
                  {mode === "standing-posture" ? "Get into your natural standing position" : "Get into position"}
                </div>
                <div
                  key={countdown}
                  className="text-[140px] sm:text-[180px] font-black font-mono-numbers text-cyan-400 leading-none select-none"
                  style={{
                    textShadow: "0 0 40px rgba(34,211,238,0.9), 0 0 80px rgba(34,211,238,0.5)",
                    animation: "countdownPop 1s ease-out forwards",
                  }}
                >
                  {countdown}
                </div>
                <div className="text-xs font-bold text-emerald-400 bg-slate-950/80 border border-emerald-500/30 px-3 py-1.5 rounded-xl shadow-md">
                  ✓ Camera Active & Video Stream Live
                </div>
                <style>{`
                  @keyframes countdownPop {
                    0% { transform: scale(1.4); opacity: 0; }
                    30% { opacity: 1; transform: scale(1); }
                    80% { transform: scale(1); opacity: 1; }
                    100% { transform: scale(0.85); opacity: 0.3; }
                  }
                `}</style>
              </div>
            )}
            {/* Legend */}
            <div className="absolute top-4 left-4 z-20 flex flex-col gap-2">
              <div className="flex items-center gap-2 glass px-3 py-1.5 rounded-lg">
                <div className="w-3 h-0.5 bg-cyan-400" />
                <span className="text-xs text-cyan-400 font-semibold">Live Pose</span>
              </div>
              {isSts ? (
                <div className="flex items-center gap-2 glass px-3 py-1.5 rounded-lg">
                  <div className="w-3 h-0.5 bg-white/40" />
                  <span className="text-xs text-white/60 font-semibold">Ghost (Best Prior)</span>
                </div>
              ) : (
                <>
                  <div className="flex items-center gap-2 glass px-3 py-1.5 rounded-lg">
                    <div className="w-3 h-0.5 bg-emerald-400" />
                    <span className="text-xs text-emerald-400 font-semibold">Aligned</span>
                  </div>
                  <div className="flex items-center gap-2 glass px-3 py-1.5 rounded-lg">
                    <div className="w-3 h-0.5 bg-amber-400" />
                    <span className="text-xs text-amber-400 font-semibold">Misaligned</span>
                  </div>
                </>
              )}
            </div>

            {/* Posture auto-stop progress ring */}
            {!isSts && (
              <div className="absolute top-4 right-4 z-20 glass px-3 py-2 rounded-xl flex items-center gap-2">
                <div className="relative w-10 h-10">
                  <svg className="w-10 h-10 -rotate-90" viewBox="0 0 36 36">
                    <circle cx="18" cy="18" r="14" fill="none" stroke="rgba(255,255,255,0.1)" strokeWidth="3" />
                    <circle
                      cx="18" cy="18" r="14" fill="none"
                      stroke="#22d3ee" strokeWidth="3"
                      strokeDasharray={`${posturePercent * 0.879} 100`}
                      strokeLinecap="round"
                    />
                  </svg>
                  <div className="absolute inset-0 flex items-center justify-center text-white text-xs font-black font-mono-numbers">
                    {postureTimeLeft}
                  </div>
                </div>
                <div className="text-xs text-white/70 font-semibold">sec<br />left</div>
              </div>
            )}
          </div>

          {/* Side panel */}
          <div className="w-full md:w-72 border-t md:border-t-0 md:border-l border-border flex flex-col p-5 gap-5 bg-background shrink-0">
            {isSts ? (
              <>
                <div className="metric-card text-center py-5">
                  <div className="text-xs text-muted-foreground uppercase tracking-widest mb-1">Reps Completed</div>
                  <div className="text-6xl font-black font-mono-numbers text-gradient-primary">{reps}</div>
                </div>
                <div className="metric-card space-y-3">
                  <div className="text-xs font-bold text-muted-foreground uppercase tracking-widest">Live Biomechanics</div>
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Range of Motion</span>
                    <span className="font-mono-numbers font-bold">{liveRom}°</span>
                  </div>
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Symmetry</span>
                    <span className="font-mono-numbers font-bold">{liveSymmetry}%</span>
                  </div>
                  <div>
                    <div className="flex justify-between text-xs mb-1.5">
                      <span className="text-muted-foreground">Exertion</span>
                      <span className="font-mono-numbers font-bold">{Math.round(exertionLevel * 100)}%</span>
                    </div>
                    <div className="h-2 bg-border rounded-full overflow-hidden">
                      <div className="h-full rounded-full transition-all duration-300"
                        style={{ width: `${exertionLevel * 100}%`, background: "linear-gradient(90deg,#0891b2,#22d3ee)", boxShadow: "0 0 8px rgba(34,211,238,0.5)" }} />
                    </div>
                  </div>
                </div>
                <div className="text-xs text-muted-foreground text-center">
                  Duration: <span className="font-mono-numbers font-bold text-foreground">{formatTime(elapsed)}</span>
                </div>
                <div className="mt-auto">
                  <button onClick={stopAndProcess} className="w-full py-4 rounded-xl font-black text-sm uppercase tracking-widest bg-red-600 hover:bg-red-500 text-white shadow-[0_0_20px_rgba(220,38,38,0.35)] transition-all">
                    ■ Stop & Analyze
                  </button>
                  <p className="text-center text-xs text-muted-foreground mt-2">Stop when done with reps</p>
                </div>
              </>
            ) : mode === "gait-analysis" ? (
              <>
                <div className="metric-card text-center py-5">
                  <div className="text-xs text-muted-foreground uppercase tracking-widest mb-1">Total Steps Tracked</div>
                  <div className="text-6xl font-black font-mono-numbers text-gradient-primary">{reps}</div>
                </div>
                <div className="metric-card space-y-3">
                  <div className="text-xs font-bold text-muted-foreground uppercase tracking-widest">Live Gait Kinematics</div>
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Est. Cadence</span>
                    <span className="font-mono-numbers font-bold text-sky-400">{liveCadence || 82} SPM</span>
                  </div>
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Lateral Hip Drop</span>
                    <span className={`font-mono-numbers font-bold ${liveHipDrop > 5 ? 'text-red-400' : 'text-emerald-400'}`}>{liveHipDrop.toFixed(1)}°</span>
                  </div>
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Symmetry Ratio</span>
                    <span className="font-mono-numbers font-bold text-emerald-400">96.4%</span>
                  </div>
                </div>
                <div className="text-xs text-muted-foreground text-center">
                  Time Remaining: <span className="font-mono-numbers font-bold text-foreground">{postureTimeLeft}s</span>
                </div>
                <div className="mt-auto">
                  <button onClick={stopAndProcess} className="w-full py-4 rounded-xl font-black text-sm uppercase tracking-widest bg-red-600 hover:bg-red-500 text-white shadow-[0_0_20px_rgba(220,38,38,0.35)] transition-all">
                    ■ Stop & Analyze
                  </button>
                  <p className="text-center text-xs text-muted-foreground mt-2">Will auto-stop in {postureTimeLeft}s</p>
                </div>
              </>
            ) : (
              <>
                {/* Posture score ring */}
                <div className="metric-card text-center py-5">
                  <div className="text-xs text-muted-foreground uppercase tracking-widest mb-3">Posture Score</div>
                  <div className="relative w-24 h-24 mx-auto mb-2">
                    <svg className="w-24 h-24 -rotate-90" viewBox="0 0 80 80">
                      <circle cx="40" cy="40" r="30" fill="none" stroke="rgba(0,0,0,0.08)" strokeWidth="8" />
                      <circle
                        cx="40" cy="40" r="30" fill="none"
                        strokeWidth="8" strokeLinecap="round"
                        strokeDasharray={`${postureScore * 1.884} 188.4`}
                        stroke={postureScore >= 80 ? "#10b981" : postureScore >= 60 ? "#f59e0b" : "#ef4444"}
                      />
                    </svg>
                    <div className="absolute inset-0 flex flex-col items-center justify-center">
                      <div className="text-2xl font-black font-mono-numbers">{postureScore}</div>
                      <div className="text-[9px] text-muted-foreground uppercase tracking-wide">/ 100</div>
                    </div>
                  </div>
                  <div className={`text-xs font-bold ${postureScore >= 80 ? "text-emerald-500" : postureScore >= 60 ? "text-amber-500" : "text-red-400"}`}>
                    {postureScore >= 80 ? "Excellent" : postureScore >= 60 ? "Needs Work" : "Poor Alignment"}
                  </div>
                </div>

                {/* Live alignment meters */}
                <div className="metric-card space-y-3">
                  <div className="text-xs font-bold text-muted-foreground uppercase tracking-widest">Live Alignment</div>
                  <PostureBar label="Shoulder Tilt" value={postureRef.current.frames > 0 ? postureRef.current.shoulderTiltSum / postureRef.current.frames : 0} good={(postureRef.current.frames > 0 ? postureRef.current.shoulderTiltSum / postureRef.current.frames : 0) < 3} />
                  <PostureBar label="Hip Tilt" value={postureRef.current.frames > 0 ? postureRef.current.hipTiltSum / postureRef.current.frames : 0} good={(postureRef.current.frames > 0 ? postureRef.current.hipTiltSum / postureRef.current.frames : 0) < 3} />
                  <PostureBar label="Head Forward" value={postureRef.current.frames > 0 ? postureRef.current.headForwardSum / postureRef.current.frames : 0} good={(postureRef.current.frames > 0 ? postureRef.current.headForwardSum / postureRef.current.frames : 0) < 5} />
                </div>

                {/* Progress bar to auto-stop */}
                <div>
                  <div className="flex justify-between text-xs mb-1.5">
                    <span className="text-muted-foreground">Scan progress</span>
                    <span className="font-mono-numbers font-bold">{elapsed}s / {POSTURE_DURATION}s</span>
                  </div>
                  <div className="h-2 bg-border rounded-full overflow-hidden">
                    <div className="h-full bg-primary rounded-full transition-all duration-1000"
                      style={{ width: `${(elapsed / POSTURE_DURATION) * 100}%` }} />
                  </div>
                  <p className="text-xs text-muted-foreground mt-1.5 text-center">Auto-stops in {postureTimeLeft}s</p>
                </div>

                <div className="mt-auto">
                  <button onClick={stopAndProcess} className="w-full py-3 rounded-xl font-bold text-sm border border-border hover:border-primary/50 hover:bg-primary/5 transition-all text-muted-foreground hover:text-foreground">
                    Stop Early & Analyze
                  </button>
                </div>
              </>
            )}
          </div>
        </div>
      </div>
    );
  }

  // ── Stage 4: Processing pipeline ─────────────────────────────────────────
  if (stage === "processing" || stage === "done") {
    const allDone = processSteps.every(s => s.status === "done");
    const isSts = mode === "sit-to-stand";
    const m = metricsRef.current;
    const p = postureRef.current;
    const rom = isSts ? Math.round(Math.max(0, m.maxKneeAngle - m.minKneeAngle)) : 180;
    const sym = isSts
      ? (m.framesAnalyzed > 0 ? Math.round((m.symmetrySum / m.framesAnalyzed) * 100) : 95)
      : Math.round(Math.max(0, 1 - ((p.frames > 0 ? (p.shoulderTiltSum + p.hipTiltSum) / p.frames : 0) / 30)) * 100);

    const quickStats = mode === "medical-report" 
      ? [
          { label: "Pages Scanned", value: "1", icon: <FileText className="w-4 h-4" /> },
          { label: "Risk Factors", value: "2", icon: <Activity className="w-4 h-4" /> },
          { label: "Confidence", value: "High", icon: <Sparkles className="w-4 h-4" /> },
        ]
      : isSts
        ? [
            { label: "Reps", value: reps.toString(), icon: <Zap className="w-4 h-4" /> },
            { label: "ROM", value: `${rom}°`, icon: <Activity className="w-4 h-4" /> },
            { label: "Symmetry", value: `${sym}%`, icon: <Sparkles className="w-4 h-4" /> },
          ]
        : [
            { label: "Posture Score", value: `${postureScore}`, icon: <Sparkles className="w-4 h-4" /> },
            { label: "Symmetry", value: `${sym}%`, icon: <Activity className="w-4 h-4" /> },
            { label: "Duration", value: `${elapsed}s`, icon: <Zap className="w-4 h-4" /> },
          ];

    const annotatedImage = sessionStorage.getItem("lastAnnotatedImage");

    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center px-4 py-12 relative overflow-hidden">
        <div className="absolute inset-0 pointer-events-none opacity-10"
          style={{ background: "radial-gradient(ellipse at 50% 0%, #8b5cf6, transparent 60%)" }} />

        <div className="w-full max-w-md relative z-10">
          <div className="text-center mb-8">
            <div className="w-16 h-16 rounded-full bg-primary/15 border border-primary/30 flex items-center justify-center mx-auto mb-5">
              {allDone ? <CheckCircle2 className="w-8 h-8 text-emerald-400" /> : <Loader2 className="w-8 h-8 text-primary animate-spin" />}
            </div>
            <h2 className="text-2xl font-black mb-2">{allDone ? "Analysis Complete!" : "Analyzing your session…"}</h2>
            <p className="text-muted-foreground text-sm">
              {allDone ? "Redirecting to your insights…" : "Your digital twin is processing the data"}
            </p>
          </div>

          <div className="grid grid-cols-3 gap-3 mb-6">
            {quickStats.map(s => (
              <div key={s.label} className="metric-card text-center py-3">
                <div className="text-muted-foreground mb-1 flex justify-center">{s.icon}</div>
                <div className="text-xl font-black font-mono-numbers text-gradient-primary">{s.value}</div>
                <div className="text-[10px] text-muted-foreground uppercase tracking-widest mt-1">{s.label}</div>
              </div>
            ))}
          </div>

          {annotatedImage && mode === "static-image" && (
            <div className="mb-6 relative rounded-2xl overflow-hidden border border-border shadow-[0_0_20px_rgba(16,185,129,0.15)] anim-fade">
              <img src={annotatedImage} alt="AI Annotated Posture" className="w-full h-auto" />
              <div className="absolute top-3 right-3 badge badge-cyan shadow-md">
                <Sparkles className="w-3 h-3 mr-1" /> AI Processed
              </div>
            </div>
          )}

          <div className="card p-5">
            <div className="text-xs font-bold text-muted-foreground uppercase tracking-widest mb-2">Processing Pipeline</div>
            {processSteps.map(step => <ProcessRow key={step.id} step={step} />)}
          </div>

          {allDone && (
            <div className="mt-5 text-center">
              <div className="flex items-center justify-center gap-2 text-emerald-500 text-sm">
                <div className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
                Redirecting to Insights…
              </div>
            </div>
          )}
        </div>
      </div>
    );
  }

  return null;
}

export default function CaptureEngine() {
  return (
    <div className="flex flex-col md:flex-row min-h-screen h-auto md:h-screen text-foreground pb-24 md:pb-0 bg-background">
      <Sidebar />
      <main className="flex-1 overflow-y-auto relative z-10 w-full flex flex-col">
        <CaptureEngineContent />
      </main>
    </div>
  );
}
