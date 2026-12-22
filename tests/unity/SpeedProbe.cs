// Times ParticleSystem.Simulate on the workload of tests/bench/benchParticles.ms: `n` live particles in
// steady state, one second of life, gravity, size and colour over lifetime, a sphere; then the same with the
// Noise module. Prints medians and bests in milliseconds; tests/unity/README.md says how it runs.
using System;
using System.Diagnostics;
using System.Globalization;
using UnityEngine;

public static class SpeedProbe {
    static ParticleSystem Make(int n, bool noise) {
        var go = new GameObject("probe");
        var ps = go.AddComponent<ParticleSystem>();
        ps.Stop(true, ParticleSystemStopBehavior.StopEmittingAndClear);
        ps.useAutoRandomSeed = false; ps.randomSeed = 7;
        var m = ps.main; m.duration = 5f; m.loop = true; m.maxParticles = n + n / 8; m.startLifetime = 1f; m.startSpeed = 3f;
        m.gravityModifier = 0.5f; m.simulationSpace = ParticleSystemSimulationSpace.World;
        var e = ps.emission; e.rateOverTime = n;
        var s = ps.shape; s.enabled = true; s.shapeType = ParticleSystemShapeType.Sphere; s.radius = 1f;
        var z = ps.sizeOverLifetime; z.enabled = true; z.size = new ParticleSystem.MinMaxCurve(1f, AnimationCurve.Linear(0f, 1f, 1f, 0f));
        var c = ps.colorOverLifetime; c.enabled = true;
        var g = new Gradient();
        g.SetKeys(new[] { new GradientColorKey(new Color(1f, 0.5f, 0.25f), 0f), new GradientColorKey(new Color(0.25f, 0.5f, 1f), 1f) },
            new[] { new GradientAlphaKey(0.5f, 0f), new GradientAlphaKey(0.5f, 1f) });
        c.color = g;
        var k = ps.noise; k.enabled = noise; k.strength = 1f; k.frequency = 0.5f; k.octaveCount = 1; k.quality = ParticleSystemNoiseQuality.High;
        return ps;
    }

    public static void Run() {
        foreach (var noise in new[] { false, true }) foreach (var n in new[] { 16384, 100000 }) {
            var ps = Make(n, noise);
            ps.Simulate(0f, false, true, false);
            for (int i = 0; i < 70; i++) ps.Simulate(1f / 60f, false, false, false);
            int steps = noise ? 60 : 200;
            var ms = new double[steps];
            for (int i = 0; i < steps; i++) {
                var w = Stopwatch.StartNew();
                ps.Simulate(1f / 60f, false, false, false);
                int live = ps.particleCount;
                ms[i] = w.Elapsed.TotalMilliseconds;
            }
            Array.Sort(ms);
            UnityEngine.Debug.Log(string.Format(CultureInfo.InvariantCulture, "SpeedProbe: noise {0} live {1} median {2:F3} best {3:F3} ms",
                noise, ps.particleCount, ms[steps / 2], ms[0]));
            UnityEngine.Object.DestroyImmediate(ps.gameObject);
        }
        UnityEngine.Debug.Log("SpeedProbe: done");
    }
}
