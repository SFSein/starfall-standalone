"""Exercise the locked regular passport client and a real slot across two processes."""

import subprocess

import pytest

from tools.project_inputs import REFERENCE_ROOT, ROOT
from tools.toolchain import lua_command


def test_d415_passport(tmp_path):
    modules = (
        "BaseBattlePass", "BaseBattlePassLevel", "BaseBattlePassReward", "BaseBattlePassport",
        "BaseTask", "BaseFeature", "BaseItem", "BasePayProduct", "BaseFashion", "BaseCard",
        "PassportData", "PassportService", "PassportMgr", "PassportWindow", "PassportBuyLevelWindow",
        "PassportBuyWindow", "RedDot_Passport",
        "TableData", "Protoc", "Proto",
    )
    if any(not (REFERENCE_ROOT / f"{name}.lua").is_file() for name in modules):
        pytest.skip("Run python -m tools.prepare_resources to prepare the D415 passport client")
    (tmp_path / "StarfallStandalone").mkdir()
    for step in ("first", "restart"):
        run = subprocess.run(
            [lua_command(), "tests/lua/passport_test.lua", str(tmp_path), str(REFERENCE_ROOT), step],
            cwd=ROOT, timeout=90, capture_output=True, encoding="utf-8", errors="replace",
        )
        assert run.returncode == 0, run.stdout + run.stderr
        assert f"PASSPORT_OK {step}" in run.stdout
