import unittest

import preflight_sim as p

SIM = "DEC3E31F-164B-430A-A2A4-4BED22DD6837"
OWNER = "2C82C3AB-F85E-40FC-9694-9DBE26410D6D"
LISTING = f"""== Devices ==
-- iOS 18.1 --
    iPhone 16 Pro ({OWNER}) (Booted)
    Niysa layers (iPhone 16 Pro) ({SIM}) (Shutdown)
-- iOS 27.2 --
    iPhone 17 (9F7AF87C-D353-4089-AF87-BCFD303BCFF9) (Booted)
"""


def run(**kw):
    args = dict(own_pid=0, sim=SIM, owner=OWNER, port=8080, min_free_gb=10, load=2.0, cpus=8, free_gb=50.0, listing=LISTING, lsof_out="", ps_out="")
    args.update(kw)
    return p.check(**args)


def failed(results):
    return [t for ok, t in results if not ok]


class PreflightSim(unittest.TestCase):
    def test_all_good(self):
        self.assertEqual(failed(run()), [])

    def test_owner_simulator_is_refused(self):
        bad = failed(run(sim=OWNER))
        self.assertEqual(len(bad), 1)
        self.assertIn("владельца", bad[0])

    def test_unknown_simulator(self):
        self.assertTrue(any("нет в списке" in t for t in failed(run(sim="00000000-0000-0000-0000-000000000000"))))

    def test_wrong_runtime(self):
        other = "9F7AF87C-D353-4089-AF87-BCFD303BCFF9"
        self.assertTrue(any("должен быть" in t for t in failed(run(sim=other))))

    def test_disk_boundary(self):
        self.assertEqual(failed(run(free_gb=10.0)), [])
        self.assertTrue(any("свободно" in t for t in failed(run(free_gb=9.99))))

    def test_load_boundary(self):
        self.assertEqual(failed(run(load=8.0, cpus=8)), [])
        self.assertTrue(any("загрузка" in t for t in failed(run(load=8.01, cpus=8))))

    def test_port_busy(self):
        self.assertTrue(any("порт 8080 занят" in t for t in failed(run(lsof_out="server 123 user"))))

    def test_foreign_flutter_on_the_layers_simulator(self):
        ps = f"""  111 /usr/bin/flutter_tools run -d {OWNER}
  222 flutter drive --target x -d {SIM}
  333 /bin/zsh -c something {SIM}
"""
        bad = failed(run(ps_out=ps))
        self.assertEqual(len(bad), 1)
        self.assertIn("222", bad[0])
        self.assertNotIn("111", bad[0])  # flutter владельца на его симуляторе не мешает
        self.assertNotIn("333", bad[0])  # посторонний процесс без слов flutter не считается

    def test_own_process_is_not_foreign(self):
        ps = f"  444 python3 preflight_sim.py --sim {SIM} flutter_tools\n"
        self.assertEqual(failed(run(ps_out=ps, own_pid=444)), [])
        self.assertEqual(p.foreign_flutter(ps, SIM, 444), [])


if __name__ == "__main__":
    unittest.main()
