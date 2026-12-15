"""Exercise token exchange against the D415 shelves, protobuf and window callbacks."""

import json
import subprocess

import pytest

from tools.project_inputs import REFERENCE_ROOT, ROOT
from tools.toolchain import lua_command


def shop_profile(level=40):
    profile = json.loads((ROOT / "config/local-seed.json").read_text(encoding="utf-8"))
    profile["actor"]["level"] = level
    for i, item in enumerate((21000201, 21000202, 21000060, 21000064, 21000025, 21000031, 21000023)):
        profile["items"].append(dict(itemUid=501+i, uin=10001, itemId=item, count=600, expireStamp=0))
    return dict(schema=1, revision=1, session=0, profile=profile)


def test_token_shop(tmp_path):
    modules = (
        "ShopService", "ShopData", "ShopWindow", "ShopTokensTipsWindow", "GetItemTips",
        "BaseShopGrid", "BaseShopPool", "BaseShop", "BaseFeature", "BaseItem", "BaseCard",
        "BaseFashion", "BaseCardGradeUp", "TableData", "Proto", "Protoc",
    )
    if not all((REFERENCE_ROOT / (name + ".lua")).is_file() for name in modules):
        pytest.skip("Run python -m tools.prepare_resources for the D415 shop modules")
    folder = tmp_path / "StarfallStandalone"
    (folder / "slots/2").mkdir(parents=True)
    (folder / "profile.json").write_text(json.dumps(shop_profile()), encoding="utf-8")
    (folder / "slots/2/profile.json").write_text(json.dumps(shop_profile(3)), encoding="utf-8")
    for phase in ("exchange", "reopen"):
        result = subprocess.run(
            [lua_command(), "tests/lua/shop_test.lua", str(REFERENCE_ROOT), str(tmp_path), phase],
            cwd=ROOT, capture_output=True, timeout=45, encoding="utf-8", errors="replace",
        )
        assert result.returncode == 0, result.stdout + result.stderr
        assert f"SHOP_OK {phase}" in result.stdout
