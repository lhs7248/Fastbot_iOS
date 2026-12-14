import unittest
from exploration_admission import evaluate, comparison


def report(policy='adaptive', n=3):
    return dict(run_id='example', exitCode=0, device='one', bundleId='sample.test',
        appVersion='1+1', sampleIntervalSeconds=1, seed=42, explorationPolicy=policy,
        exploration=dict(elapsedSeconds=600, completed=True, stopReason='time_budget',
                         evidenceStatus='complete', finalSnapshotAvailable=True),
        nativeCrash={'status':'passed'}, acceptance=dict(tool_acceptance={'passed':True},
            performance={'full_metrics_passed':True}),
        explorationMetrics=dict(executed=200,loopRatio=.15,invalidRatio=.1,longestRegion=90,restarts=0,
            graph=dict(tabs=5,reachedTabs=5,moduleAnchors=n), interaction={'naturalExitGate':True},
            coverage=dict(region=5,module=n,scene=n,transition=n)))


class Admission(unittest.TestCase):
    def test_wall_time_never_offsets_stalls(self):
        r=report()
        s=r['exploration']
        s.update(elapsedSeconds=625,effectiveSeconds=625,startupSeconds=1,
                 relaunchSeconds=3,interactionStallSeconds=21,observationTailSeconds=1)
        self.assertEqual(evaluate(r,600)['effectiveSeconds'],599)
        self.assertFalse(evaluate(r,600)['checks']['duration'])
        s.update(elapsedSeconds=626,effectiveSeconds=600)
        self.assertTrue(evaluate(r,600)['checks']['duration'])
        s['interactionStallSeconds']=-1
        self.assertFalse(evaluate(r,600)['checks']['duration'])

    def test_incomplete_evidence(self):
        self.assertFalse(evaluate({},600)['stagePassed'])
        self.assertFalse(evaluate(report(),1800)['stagePassed'])
        r=report()
        r['explorationMetrics']['restarts']=1
        self.assertFalse(evaluate(r,600)['stagePassed'])
        r['explorationMetrics'].update(restarts=0,invalidRatio=float('nan'))
        self.assertFalse(evaluate(r,600)['stagePassed'])

    def test_equal_pair(self):
        shadow=report('shadow',2)
        self.assertTrue(comparison(shadow,report())['eligibleForEndurance'])
        self.assertFalse(comparison(shadow,report(n=2))['eligibleForEndurance'])
        for key in ('device','appVersion','seed','bundleId'):
            self.assertFalse(comparison(shadow,dict(report(),**{key:None}))['comparable'])
        shadow['exploration']['elapsedSeconds']=590
        self.assertIsNone(comparison(shadow,report())['delta']['scene'])

class StageTests(unittest.TestCase):
    def test_no_endurance_on_failed_pair(self):
        from validate_exploration import validate
        seen=[]
        def run(policy, seed, minutes):
            seen.append(minutes)
            return dict(report(policy), seed=seed)
        self.assertFalse(validate([42,43,44],run,lambda x:None))
        self.assertEqual(seen,[10,10])

    def test_alternation_and_stop_after_shortfall(self):
        from validate_exploration import validate
        seen=[]
        def run(policy,seed,minutes):
            seen.append((policy,minutes))
            r=dict(report(policy,3 if policy=='adaptive' else 2),seed=seed)
            r['exploration']['elapsedSeconds']=minutes*60-(1 if minutes==90 else 0)
            return r
        self.assertFalse(validate([42,43,44],run,lambda x:None))
        self.assertEqual(seen[2:4],[('adaptive',10),('shadow',10)])
        self.assertEqual(seen[-2:],[('adaptive',30),('adaptive',90)])
