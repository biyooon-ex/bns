# phototaxis への回答（bns から、2026-12-11）

phototaxis からの依頼（`~/git/bns/docs/phototaxis_requests_handoff.md`、
「zenohd を再起動した直後に名前が引けない時間がある」）への回答。bns 側の
記録は `~/git/bns/docs/design_notes.md` の決定 35。

## 結論

- 見立てのとおり、決定 16 のとおりの振る舞いで、不具合ではない。
- **bns の既定の `check_interval`（60 秒）は変えない**。どれだけ早く名前を
  戻したいかは、アプリが `check_interval:` で決める。
- README に、zenohd を再起動したあとの振る舞い（依頼の 4-1）と、
  `:registered` の意味（4-3）を書いた。
- bns の API とコードの振る舞いは、この依頼では変えていない（README と説明文が
  変わっただけ）。
- **bns は v0.2.0 に上げてほしい**。この回答の README の変更は v0.2.0 に入って
  いる。mix.exs の依存は `{:bns, github: "biyooon-ex/bns", tag: "v0.2.0"}`。
  変更点は `~/git/bns/CHANGELOG.md`。phototaxis が今使っている 83efe4e から
  v0.2.0 までの違いは、上の README と `Bns.status/0` の説明だけで、コードは同じ。

## 依頼への答え

### 4-1. README（入れた）

README の「How it works」に「After zenohd restarts」（日本語は「仕組み」の
「zenohd を再起動したあと」）を足した。

- Storage がメモリなら、zenohd の再起動で名前のレコードはすべて消える。
- セッションが自分でつながり直した BEAM は ZID も変わらず気づかないので、
  次の確認（最大で `check_interval`、既定 60 秒後）でレコードを書き直す。
- それまでは、ほかの BEAM からは `{:error, :not_found}` に見える。
- 早く戻したいときは `:check_interval` を短くする。確認 1 回の費用は Zenoh の
  get 2 本。ESP32 では get がスケジューラを塞ぐので長めのまま。

### 4-2. 早く戻す仕組み（今は入れない）

- 案 1（ルーターの ZID が変わったらすぐ確かめる）: 依頼書のとおり、変わった
  ことに気づくのが次の確認のときなので、それだけでは早くならない。
- 案 2（つながり直しを合図にする）: bns の「あとで足す候補」として設計メモに
  残した。ZenohexPico（alpha.5）には liveliness が無く、Zenohex でも、自分の
  トークンの宣言し直しが自分に届くかなど試していない点が多い。
- 案 3（既定を短くする）: どれだけ急ぐかはアプリが決めることなので、bns の
  既定は変えない。
- 結果として案 4。急ぐなら、phototaxis の `Phototaxis.Zenoh` で bns を起動する
  ときに `check_interval:` を渡す。BeagleBone Green（Zenohex）なら、例えば
  `check_interval: 10_000` で最悪 10 秒、費用は 10 秒ごとに get 2 本
  （BBG で同じ 2 本を使う `list(fresh: true)` は 10 ms だった。設計メモ 7.6）。

### 4-3. `:registered` の意味（入れた）

README の状態の表で `:registered` を「This BEAM held the name at its last
check.」（日本語は「前の確認の時点で、この BEAM が名前を持っていた。」）に
書き直し、表の下に「状態は前の確認の結果で、Storage からレコードが消えても
次の確認までは `:registered` のまま」と足した。`Bns.status/0` の説明にも
同じことを書いた。

## phototaxis / migsvtree 側で考えてほしいこと

- `{:error, :not_found}` は、bns から見ると「今、その名前を持つ生きた BEAM の
  レコードが無い」で、「相手が落ちている」と「レコードがまだ書き直されていない」
  を区別できない。migsvtree の `{:no_such_destination, to}` のログを読むときは、
  zenohd の再起動のあと `check_interval` 以内なら後者の可能性がある、と考える
  必要がある。
- 区別したいなら、相手の生存を名前と別に知る手段（例えば相手の buid を前に
  引いて覚えておき、その相手の ZID がルーターにつながっているかを見る）が要る。
  今の bns にその API は無い。必要になったら依頼してほしい。
- RPi2 の zenohd（`~/git/nerves_zenohd`）に移すと、RPi2 の再起動や電源断でも
  同じことが起きる。Storage を永続のもの（filesystem や RocksDB の
  バックエンド。zenohd にそのプラグインを入れる必要がある）にすれば、再起動で
  レコードは消えない（その場合、いなくなった BEAM のレコードは残るが、
  ZID が生きていないので無視される。決定 11）。
