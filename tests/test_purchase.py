"""D415 shop services, numeric protobuf maps and slot-backed entitlements."""

import subprocess

import pytest

from tools.project_inputs import REFERENCE_ROOT, ROOT
from tools.toolchain import lua_command


def test_purchase_entitlements(tmp_path):
    modules = (
        "BasePayProduct", "BaseGift", "BaseGiftReward", "BaseGiftPage", "BaseItem",
        "BaseFashion", "BaseCard", "BaseActivityAgreement", "BaseActivityAgreementReward",
        "BaseActivityPayWeek", "BaseFeature", "BaseBattlePassport", "BaseBattlePass",
        "BaseBattlePassLevel", "BaseTask", "ShopData", "ShopService", "ShopMgr",
        "ShopWindow", "Proto", "Protoc", "TableData", "GetItemTips",
    )
    if any(not (REFERENCE_ROOT / f"{name}.lua").is_file() for name in modules):
        pytest.skip("Run python -m tools.prepare_resources for the locked D415 shop client")
    (tmp_path / "StarfallStandalone").mkdir()
    for step in ("first", "restart"):
        run = subprocess.run(
            [lua_command(), "tests/lua/purchase_test.lua", str(tmp_path), str(REFERENCE_ROOT), step],
            cwd=ROOT, capture_output=True, timeout=90, encoding="utf-8", errors="replace",
        )
        assert run.returncode == 0, run.stdout + run.stderr
        assert f"PURCHASE_OK {step}" in run.stdout
