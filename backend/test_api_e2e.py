import json
import os
import sys
import tempfile
import unittest
from collections import Counter

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import database
import main
import models


class BackendEndToEndTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmpdir = tempfile.TemporaryDirectory()
        cls._db_path = os.path.join(cls._tmpdir.name, "test_physiotwin.db")
        cls._engine = create_engine(
            f"sqlite:///{cls._db_path}",
            connect_args={"check_same_thread": False},
        )
        cls._TestingSessionLocal = sessionmaker(
            autocommit=False, autoflush=False, bind=cls._engine
        )
        models.Base.metadata.create_all(bind=cls._engine)

        def override_get_db():
            db = cls._TestingSessionLocal()
            try:
                yield db
            finally:
                db.close()

        main.app.dependency_overrides[database.get_db] = override_get_db
        cls.client = TestClient(main.app)
        cls.user_id = "e2e-test-user"

    @classmethod
    def tearDownClass(cls):
        main.app.dependency_overrides.clear()
        cls._engine.dispose()
        cls._tmpdir.cleanup()

    def test_01_no_duplicate_routes_and_health(self):
        routes = [
            (tuple(sorted(r.methods)), r.path)
            for r in main.app.routes
            if hasattr(r, "methods")
        ]
        dups = {k: v for k, v in Counter(routes).items() if v > 1}
        self.assertEqual(dups, {})
        res = self.client.get("/api/health")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json().get("status"), "ok")

    def test_02_user_create_upsert_and_patch(self):
        payload = {
            "user_id": self.user_id,
            "email": "e2e@physiotwin.app",
            "age": 28,
            "sex": "male",
            "height": 178.0,
            "weight": 74.0,
            "mode": "Athlete Performance",
            "goals": "ACL symmetry & power",
            "consent": True,
        }
        r1 = self.client.post("/users/", json=payload)
        self.assertEqual(r1.status_code, 200)
        r2 = self.client.patch(f"/users/{self.user_id}", json={"weight": 75.5})
        self.assertEqual(r2.status_code, 200)
        self.assertAlmostEqual(r2.json()["weight"], 75.5)

    def test_03_sparse_wearable_no_500_injury_risk(self):
        r = self.client.post(
            f"/wearables/sync/{self.user_id}",
            json={"source": "manual_checkin", "heart_rate": 64},
        )
        self.assertEqual(r.status_code, 200)
        risk = self.client.get(f"/analytics/injury-risk/{self.user_id}")
        self.assertEqual(risk.status_code, 200)
        data = risk.json()
        self.assertIn("risk_score", data)
        self.assertIn("acwr", data)

    def test_04_vision_session_normalized_mobility_and_dashboard(self):
        # Test standing posture with rom=135 deg -> normalized against 180 deg -> 75.0 (never >100%)
        vision_payload = {
            "user_id": self.user_id,
            "task_type": "standing-posture",
            "joint_angles_json": json.dumps({
                "shoulderTilt": 6.5,
                "hipTilt": 4.2,
                "headForward": 9.0,
                "kneeValgus": 7.5,
                "trunkLean": 5.0,
            }),
            "rom": 135.0,
            "movement_speed": 1.0,
            "symmetry": 0.91,
            "stability": 0.86,
            "camera_quality": "Good",
            "kinematics": [
                {
                    "timestamp_ms": 0,
                    "angles": {"leftKnee": 172, "rightKnee": 170},
                    "stress": {"left_knee": 40, "lumbar": 35},
                },
                {
                    "timestamp_ms": 1200,
                    "angles": {"leftKnee": 132, "rightKnee": 146},
                    "stress": {"left_knee": 55, "lumbar": 42},
                },
            ],
        }
        r = self.client.post("/sessions/vision", json=vision_payload)
        self.assertEqual(r.status_code, 200)

        dash = self.client.get(f"/analytics/dashboard/{self.user_id}")
        self.assertEqual(dash.status_code, 200)
        d = dash.json()
        self.assertLessEqual(d["mobility"], 100.0)
        self.assertGreater(d["mobility"], 0.0)
        self.assertGreater(d["stability"], 0.0)
        self.assertGreater(d["quality"], 0.0)

        # Call dashboard again and verify leaderboard stays deduplicated
        self.client.get(f"/analytics/dashboard/{self.user_id}")
        lb = self.client.get(f"/analytics/leaderboard?user_id={self.user_id}")
        self.assertEqual(lb.status_code, 200)
        rows = lb.json()
        user_rows = [row for row in rows if row.get("user_id") == self.user_id]
        self.assertEqual(len(user_rows), 1)

    def test_05_workouts_and_strain_and_soreness_persistence(self):
        # Seed an exercise in test DB
        db = self._TestingSessionLocal()
        try:
            ex = models.Exercise(
                id="ex_squat_test",
                name="Barbell Back Squat",
                primary_muscle="quads",
                secondary_muscles="glutes,lumbar",
                equipment="barbell",
                category="strength",
            )
            db.add(ex)
            db.commit()
        finally:
            db.close()

        w_res = self.client.post(f"/workouts/{self.user_id}", json={"name": "Lower Strength"})
        self.assertEqual(w_res.status_code, 200)
        wid = w_res.json()["id"]

        we_res = self.client.post(
            f"/workouts/{wid}/exercises",
            json={"exercise_id": "ex_squat_test", "order_index": 0},
        )
        self.assertEqual(we_res.status_code, 200)
        we_id = we_res.json()["id"]

        set_res = self.client.post(
            f"/workouts/{wid}/exercises/{we_id}/sets",
            json={"set_number": 1, "set_type": "normal", "weight_kg": 100.0, "reps": 8, "rpe": 8.0, "is_completed": True},
        )
        self.assertEqual(set_res.status_code, 200)

        fin_res = self.client.patch(
            f"/workouts/{wid}",
            json={"duration_seconds": 2700, "notes": "Solid depth"},
        )
        self.assertEqual(fin_res.status_code, 200)
        self.assertAlmostEqual(fin_res.json()["total_volume_kg"], 800.0)

        stats = self.client.get(f"/workouts/{self.user_id}/stats")
        self.assertEqual(stats.status_code, 200)
        self.assertGreaterEqual(stats.json()["acute_load"], 800.0)

        sore_save = self.client.post(
            f"/strain/soreness/{self.user_id}",
            json={"zone_scores": {"left_knee": 6, "lumbar": 4}, "session_rpe": 8, "notes": "Post-squat"},
        )
        self.assertEqual(sore_save.status_code, 200)
        sore_get = self.client.get(f"/strain/soreness/{self.user_id}")
        self.assertEqual(sore_get.status_code, 200)
        self.assertEqual(sore_get.json()["zone_scores"]["left_knee"], 6)
        self.assertEqual(sore_get.json()["session_rpe"], 8)

    def test_06_nutrition_zero_defaults_and_seed_week(self):
        # Empty day should report 0% micros, not inflated mock RDA numbers
        empty_daily = self.client.get(f"/nutrition/daily/{self.user_id}")
        self.assertEqual(empty_daily.status_code, 200)
        self.assertEqual(empty_daily.json()["totals"]["calories"], 0.0)
        self.assertEqual(empty_daily.json()["totals"]["micros"]["iron_pct"], 0)

        seed_res = self.client.post(f"/nutrition/seed-week/{self.user_id}")
        self.assertEqual(seed_res.status_code, 200)
        self.assertEqual(seed_res.json()["days"], 7)

        daily = self.client.get(f"/nutrition/daily/{self.user_id}")
        self.assertEqual(daily.status_code, 200)
        self.assertGreater(daily.json()["totals"]["calories"], 1000)

        week = self.client.get(f"/nutrition/week/{self.user_id}")
        self.assertEqual(week.status_code, 200)
        self.assertEqual(len(week.json()["nutrition"]), 7)

    def test_07_programs_readiness_pdf_clinic_and_ai_fallbacks(self):
        prog = self.client.post(f"/programs/generate/{self.user_id}")
        self.assertEqual(prog.status_code, 200)
        prog_data = prog.json()
        self.assertEqual(len(prog_data["weeks"]), 4)

        save_prog = self.client.post(
            f"/programs/progress/{self.user_id}",
            json={
                "program_title": prog_data["title"],
                "program_json": prog_data,
                "completed_tasks": {"1_0": True, "1_1": True, "1_2": True},
            },
        )
        self.assertEqual(save_prog.status_code, 200)
        self.assertGreater(save_prog.json()["adherence_pct"], 0.0)

        get_prog = self.client.get(f"/programs/progress/{self.user_id}")
        self.assertEqual(get_prog.status_code, 200)
        self.assertTrue(get_prog.json()["completed_tasks"]["1_0"])

        # Binary PDF export + HTML alternate format
        pdf_res = self.client.get(f"/analytics/report/pdf/{self.user_id}")
        self.assertEqual(pdf_res.status_code, 200)
        self.assertEqual(pdf_res.headers.get("content-type"), "application/pdf")
        self.assertTrue(pdf_res.content.startswith(b"%PDF-"))

        html_res = self.client.get(f"/analytics/report/pdf/{self.user_id}?format=html")
        self.assertEqual(html_res.status_code, 200)
        self.assertIn("text/html", html_res.headers.get("content-type", ""))

        # Clinical seed & trends
        c_seed = self.client.post(f"/api/clinic/seed-demo/{self.user_id}")
        self.assertEqual(c_seed.status_code, 200)
        trends = self.client.get(f"/api/clinic/metrics/trends/{self.user_id}")
        self.assertEqual(trends.status_code, 200)
        self.assertGreater(len(trends.json().get("metrics", [])), 0)

        # AI fallback sanity (clean clinical data even without GROQ_API_KEY)
        insights = self.client.post(f"/analytics/deep-insights/{self.user_id}")
        self.assertEqual(insights.status_code, 200)
        self.assertGreater(len(insights.json().get("insights", "")), 20)

        chat = self.client.post(
            f"/analytics/chat/{self.user_id}",
            json={"messages": [{"role": "user", "content": "What is my knee risk?"}]},
        )
        self.assertEqual(chat.status_code, 200)
        self.assertGreater(len(chat.json().get("response", "")), 20)

    def test_08_scan_updates_analytics_projections_and_telemetry(self):
        scan_user = "dynamic-scan-user"
        self.client.post("/users/", json={"user_id": scan_user, "email": "scan@physiotwin.app", "weight": 80.0})

        # Clean low-deviation scan
        r_clean = self.client.post("/sessions/vision", json={
            "user_id": scan_user,
            "task_type": "Squat-Analysis",
            "joint_angles_json": json.dumps({"Shoulder Tilt": 0.5, "Hip Tilt": 0.5, "Head Forward": 1.0, "Knee Valgus": 0.5, "Trunk Lean": 1.0}),
            "rom": 120.0,
            "movement_speed": 12.0,
            "symmetry": 0.99,
            "stability": 0.97,
            "kinematics": [],
        })
        self.assertEqual(r_clean.status_code, 200)
        clean_zones = r_clean.json()["zone_risks"]

        # Elevated valgus + tilt scan must shift zone risks, projections & deep telemetry significantly
        r_strain = self.client.post("/sessions/vision", json={
            "user_id": scan_user,
            "task_type": "Squat-Analysis",
            "joint_angles_json": json.dumps({"Shoulder Tilt": 7.0, "Hip Tilt": 6.5, "Head Forward": 9.0, "Knee Valgus": 16.5, "Trunk Lean": 10.0}),
            "rom": 95.0,
            "movement_speed": 18.0,
            "symmetry": 0.81,
            "stability": 0.72,
            "kinematics": [
                {"timestamp_ms": 0, "angles": {"Left Knee": 160, "Right Knee": 162, "Knee Valgus": 2.0}, "stress": {"left_knee": 20}},
                {"timestamp_ms": 400, "angles": {"Left Knee": 100, "Right Knee": 125, "Knee Valgus": 16.5}, "stress": {"left_knee": 78}},
            ],
        })
        self.assertEqual(r_strain.status_code, 200)
        strain_zones = r_strain.json()["zone_risks"]
        self.assertGreater(strain_zones["left_knee"], clean_zones["left_knee"] + 40)
        self.assertGreater(strain_zones["lumbar"], clean_zones["lumbar"] + 30)

        # Projections must not 500 when untouched zones exist
        proj = self.client.get(f"/analytics/projections/{scan_user}")
        self.assertEqual(proj.status_code, 200)
        self.assertEqual(len(proj.json()), 3)

        # Analytics summary returns percentage-scaled symmetry (0..100, not 0.81)
        summary = self.client.get(f"/analytics/summary/{scan_user}")
        self.assertEqual(summary.status_code, 200)
        rom_trend = summary.json()["rom_trend"]
        self.assertGreater(rom_trend[-1]["symmetry"], 50.0)

        # Deep insights returns live telemetry derived from body mass 80kg & knee valgus
        insights = self.client.post(f"/analytics/deep-insights/{scan_user}")
        self.assertEqual(insights.status_code, 200)
        body = insights.json()
        self.assertIn("telemetry", body)
        self.assertEqual(body["telemetry"]["user_weight_kg"], 80.0)
        self.assertGreater(body["telemetry"]["valgus_velocity_deg_s"], 20.0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
