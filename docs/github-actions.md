# Phát hành bằng GitHub Actions

`.github/workflows/release.yml` build từ đầu trên máy của GitHub, rồi chạy
`scripts/release.sh` (xem [Bản tự cập nhật](self-update.md)): ra `.tar.xz` cho Linux, `.dmg` đã ký và notarize cho macOS,
`.win64.zip` và bộ cài `-setup.exe` cho Windows, kèm file `.mar` đã ký và `update.xml` cho từng hệ điều hành. Linux
và Windows build trên Ubuntu 24.04 (Windows build chéo, `OPZ_TARGET=win`), macOS build trên
macOS 26 Apple Silicon (runner `macos-26`, Xcode mới nhất có sẵn) vì phải ký và notarize trên Mac.

- **Push tag `v*`** (vd. `git tag v159.0.1-2 && git push origin v159.0.1-2`): build cả ba
  và **phát hành**, sau khi lần chạy được duyệt (xem dưới). Mọi máy đã cài sẽ tự cập nhật.
- **Khi phát hành**, mỗi job còn tải bộ cài lên GitHub Release của phiên bản (tag là số phiên bản
  không có `v`, vd. `159.0.1`, để không tự kích hoạt workflow), với tên cố định `opz-mac.dmg`,
  `opz-win64-setup.exe`, `opz-win64.zip`, `opz-linux-x86_64.tar.xz`. Trang web tải qua
  `https://github.com/phuccntttb/opz-browser/releases/latest/download/<tên file>`. Release chỉ được
  đánh dấu Latest khi có đủ cả bốn file (`.github/ci-github-release.sh`). Bản cập nhật tự động
  (`.mar`, `update.xml`) vẫn nằm trên server của Opz.
- **Actions → Release → Run workflow**: chọn hệ điều hành; mặc định không phát hành, chỉ
  build. Bộ cài nằm ở mục Artifacts của lần chạy, giữ 14 ngày.
- Lần đầu biên dịch toàn bộ Firefox, mất vài tiếng mỗi hệ điều hành; giới hạn là 6 tiếng mỗi
  job. Kết quả biên dịch (sccache) được giữ trong cache của Actions, kể cả khi build lỗi hay
  hết giờ (bước Build tự dừng ở phút 320), nên các lần sau chỉ biên dịch lại phần thay đổi.

**Duyệt trước khi chạy.** Cả ba job chạy trong environment `release` của repo. Mỗi lần chạy
(push tag hay bấm tay, có phát hành hay không) dừng ở trạng thái Waiting cho đến khi người duyệt
vào Actions → lần chạy đó → **Review deployments** → Approve; GitHub gửi email khi có lần chạy
chờ duyệt. Một lần duyệt mở cho các job đang chờ. Không ai duyệt trong 30 ngày thì lần chạy bị
huỷ.

Các chốt này nằm trong cài đặt của repo trên GitHub, không nằm trong git. Repo mới (hoặc tạo
lại) phải đặt lại trước khi chạy `scripts/ci-secrets.sh`:

| Ở đâu | Cài đặt |
|---|---|
| Settings → Environments → `release` | Required reviewers: chủ repo. Không cho admin bỏ qua. Deployment branches and tags: chỉ nhánh `main` và tag `v*` |
| Settings → Rules → Rulesets, tag `v*` | Chặn sửa và xoá: tag đã push thì không trỏ sang commit khác được |
| Settings → Rules → Rulesets, nhánh mặc định | Chặn force-push và xoá nhánh |

- Tag phát hành không dùng lại được: build lại thì dùng tag mới (`v159.0.1-2`) hoặc bấm tay.
- Các chốt chặn phát hành nhầm, và chặn workflow trên nhánh khác lấy secret. Chúng **không**
  chặn được người đã chiếm tài khoản chủ repo: người đó tự duyệt và tự gỡ chốt được. Tài khoản
  phải bật xác thực hai lớp.

**Cài đặt một lần** (trên Mac đang giữ khoá, `gh` đăng nhập tài khoản có quyền với repo):

```bash
scripts/ci-secrets.sh
```

Script đặt các secret sau vào environment `release` (không đặt ở mức repo: secret mức repo được
đưa cho mọi workflow trên mọi nhánh mà không cần duyệt), rồi in ra dòng `authorized_keys` cho server và hỏi có thêm luôn qua
`ssh sg-1` không:

| Secret | Từ đâu |
|---|---|
| `MAR_PRIMARY_KEY` | `$FFB_ROOT/keys/mar/primary.key.pem` |
| `MAC_DEVELOPER_ID_P12`, `MAC_DEVELOPER_ID_P12_PASSWORD` | chứng chỉ Developer ID trong Keychain, khoá `$FFB_ROOT/keys/developer-id/`, kèm chứng chỉ trung gian của Apple |
| `APPLE_ID`, `APPLE_APP_PASSWORD` | nhập khi chạy (app-specific password) |
| `DEPLOY_SSH_KEY` | khoá mới `$FFB_ROOT/keys/ci/opz_deploy` |

- Khoá deploy chỉ dùng được cho `rrsync /srv/opz/updates`. Nó không mở shell được và không
  ghi được ra ngoài thư mục đó.
- Secret không được đưa cho workflow chạy từ pull request của fork. Workflow này cũng chỉ
  chạy khi push tag hoặc bấm tay, tức là chỉ người có quyền ghi vào repo mới kích hoạt được.
- Ai giữ được `MAR_PRIMARY_KEY` **và** ghi được lên server thì đẩy được bản cập nhật tới mọi
  máy. Chỉ cấp quyền ghi repo cho người tin cậy.
- Các action được ghim theo commit, tag phát hành ghi trong comment bên cạnh: tag có thể bị
  trỏ sang mã khác, commit thì không. Khi cần lên bản mới, lấy commit của tag mới bằng
  `git ls-remote --tags https://github.com/actions/<tên>`.
- `actions/checkout` chạy với `persist-credentials: false`, nên token của job không nằm lại
  trong `.git/config` của bản checkout được chép sang ổ build. Các bước cần token (`gh`) nhận
  nó qua `GH_TOKEN`.
- Gói Python `mar` ký MAR cho bản Windows được `bootstrap.sh` cài từ
  `scripts/mar-requirements.txt` (ghim phiên bản và sha256 từng file, không build từ source),
  trước bước build. Sau khi khoá ký đã có trên runner thì không còn gì được tải về.

[← Mục lục](../README.md)
