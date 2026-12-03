#!/usr/bin/env python3
"""两步验证多个验证器的端到端测试（scripts/e2e.sh 在最后调用；只用标准库）。

  e2e-totp.py admin <服务器地址> <管理员> <密码> <工作目录>
      管理员：首次登录绑定第一个验证器 → 再加一个（要当前密码 + 已有验证器的验证码）→ 两个的验证码都能登录 →
      删掉第一个后它的验证码不能再登录 → 最后一个不能删 → 密码 / 已有验证码不对时不让加
  e2e-totp.py user <服务器地址> <galaxy-dev> <已登录的 galaxy-dev 数据目录> <用户名> <密码> <工作目录>
      普通用户：开两步验证 → 再加一台手机 → 两个都能登录（galaxy-dev login 带 GALAXY_DEV_TOTP）→ 删一个 → 删最后一个即关闭
"""
import importlib.util
import json
import os
import ssl
import subprocess
import sys
import urllib.error
import urllib.request

sys.dont_write_bytecode = True  # 加载 e2e-update-tool.py 时别在 scripts/ 里留 __pycache__
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("e2e_update_tool", os.path.join(HERE, "e2e-update-tool.py"))
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)
totp = tool.totp


def fail(msg):
    sys.exit("失败：" + msg)


def expect(cond, msg):
    if not cond:
        fail(msg)
    print("通过：" + msg)


def admin_test(host, user, password, work):
    secret_file = os.path.join(work, "totp-admin-1.txt")
    a = tool.Admin(host)
    a.login(user, password, secret_file)  # 第一次登录时绑定第一个验证器
    s1 = open(secret_file).read().strip()
    code, r = a.call("/totp")
    expect(code == 200 and len(r["authenticators"]) == 1, "首次登录绑定后有 1 个验证器")
    first_id = r["authenticators"][0]["id"]

    code, r = a.call("/totp/setup", {})
    expect(code == 200 and r.get("secret"), "已登录后能生成第二个验证器的二维码")
    s2 = r["secret"]
    code, r = a.call("/totp/verify", {"code": totp(s2), "name": "Second", "password": "wrong-pass", "current_code": totp(s1)})
    expect(code == 400 and r["error"]["code"] == "password_invalid", "密码不对不让加")
    bad = "%06d" % ((int(totp(s1)) + 1) % 1000000)
    code, r = a.call("/totp/verify", {"code": totp(s2), "name": "Second", "password": password, "current_code": bad})
    expect(code == 400 and r["error"]["code"] == "totp_current_invalid", "已有验证器的验证码不对不让加")
    code, r = a.call("/totp/verify", {"code": totp(s2), "name": "Second", "password": password, "current_code": totp(s1)})
    expect(code == 200, "带上密码和已有验证器的验证码后加上了第二个")
    code, r = a.call("/totp")
    names = [x["name"] for x in r["authenticators"]]
    expect(len(names) == 2 and names[1] == "Second", "现在有 2 个验证器：%s" % names)
    code, r = a.call("/me")
    expect(r["admin"]["totp_count"] == 2, "管理员信息里验证器数量是 2")

    for s, n in ((s1, "第一个"), (s2, "第二个")):
        b = tool.Admin(host)
        code, r = b.call("/login", {"username": user, "password": password, "totp_code": totp(s)})
        expect(code == 200 and r.get("stage") == "done", "用%s验证器的验证码能登录" % n)

    code, r = a.call("/totp/%d/remove" % first_id, {"password": password, "code": totp(s2)})
    expect(code == 200, "删掉第一个验证器")
    b = tool.Admin(host)
    code, r = b.call("/login", {"username": user, "password": password, "totp_code": totp(s1)})
    expect(code == 401, "删掉的验证器的验证码不能再登录")
    code, r = a.call("/totp")
    last = r["authenticators"][0]["id"]
    code, r = a.call("/totp/%d/remove" % last, {"password": password, "code": totp(s2)})
    expect(code == 409 and r["error"]["code"] == "totp_last", "管理员最后一个验证器不能删")
    open(secret_file, "w").write(s2)


class UserApi:
    def __init__(self, host, token):
        self.base = f"https://{host}/api/v1"
        self.token = token
        self.ctx = ssl.create_default_context()
        self.ctx.check_hostname = False
        self.ctx.verify_mode = ssl.CERT_NONE

    def call(self, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method="POST" if data is not None else "GET")
        r.add_header("Authorization", "Bearer " + self.token)
        if data is not None:
            r.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(r, context=self.ctx, timeout=30) as resp:
                text = resp.read().decode()
                return resp.status, (json.loads(text) if text.strip() else {})
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors="replace")
            try:
                return e.code, json.loads(text)
            except ValueError:
                return e.code, {"raw": text}


def dev_login(dev, addr, user, password, code, work, tag):
    d = os.path.join(work, "totp-login-" + tag)
    env = dict(os.environ)
    if code:
        env["GALAXY_DEV_TOTP"] = code
    # galaxy-dev 输出 UTF-8；Windows 上默认按系统代码页解码会出错，明确按 UTF-8 读
    p = subprocess.run([dev, "--data", d, "login", addr, user, password], env=env, capture_output=True, encoding="utf-8", errors="replace", timeout=120)
    return p.returncode == 0, (p.stdout + p.stderr).strip().splitlines()[-1:] or [""]


def user_test(addr, dev, ctl_dir, user, password, work):
    host = addr.split("#")[0]
    saved = json.load(open(os.path.join(ctl_dir, "controller.json")))
    u = UserApi(host, saved["token"])
    code, r = u.call("/auth/totp")
    expect(code == 200 and r["authenticators"] == [], "还没开两步验证时没有验证器")

    code, r = u.call("/auth/totp/setup", {})
    s1 = r["secret"]
    code, r = u.call("/auth/totp/verify", {"code": totp(s1), "name": "iPhone"})
    expect(code == 200, "开两步验证（第一个验证器不用别的验证码）")
    ok, out = dev_login(dev, addr, user, password, None, work, "none")
    expect(not ok, "开了两步验证后不带验证码不能登录：%s" % out)

    code, r = u.call("/auth/totp/setup", {})
    s2 = r["secret"]
    code, r = u.call("/auth/totp/verify", {"code": totp(s2), "name": "Android"})
    expect(code == 400 and r["error"]["code"] == "totp_current_invalid", "已有验证器时不带它的验证码不让加")
    code, r = u.call("/auth/totp/verify", {"code": totp(s2), "name": "Android", "current_code": totp(s1)})
    expect(code == 200, "带上已有验证器的验证码加上第二台手机")
    code, r = u.call("/auth/totp")
    lst = r["authenticators"]
    expect([x["name"] for x in lst] == ["iPhone", "Android"], "两个验证器：%s" % [x["name"] for x in lst])

    for s, n in ((s1, "1"), (s2, "2")):
        ok, out = dev_login(dev, addr, user, password, totp(s), work, n)
        expect(ok, "用第 %s 个验证器的验证码能登录：%s" % (n, out))

    code, r = u.call("/auth/totp/remove", {"id": lst[0]["id"], "code": totp(s2)})
    expect(code == 200, "删掉第一台手机的验证器")
    ok, out = dev_login(dev, addr, user, password, totp(s1), work, "removed")
    expect(not ok, "删掉的验证器的验证码不能再登录")
    code, r = u.call("/auth/totp/remove", {"id": lst[1]["id"], "code": totp(s2)})
    expect(code == 200, "删掉最后一个验证器（即关闭两步验证）")
    ok, out = dev_login(dev, addr, user, password, None, work, "off")
    expect(ok, "关闭后不带验证码照常登录：%s" % out)


if __name__ == "__main__":
    if len(sys.argv) >= 6 and sys.argv[1] == "admin":
        admin_test(*sys.argv[2:6])
    elif len(sys.argv) >= 8 and sys.argv[1] == "user":
        user_test(*sys.argv[2:8])
    else:
        sys.exit(__doc__)
    print("两步验证多个验证器测试通过（%s）" % sys.argv[1])
