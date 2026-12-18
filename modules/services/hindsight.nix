{ self, ... }:
{
  # Hindsight（https://github.com/vectorize-io/hindsight）：coding agent 的
  # 「记忆服务」。一个进程 hindsight-api，HTTP 在 127.0.0.1:8888，MCP 挂在
  # /mcp，数据全在 PostgreSQL（pgvector）。
  #
  # 只导出 sysModules：消费方是 devbox（system-manager 的 x86_64-linux，没有
  # NixOS 的 nginx/ACME 那层）；以后要在真 NixOS 机器上跑，把这个文件里的
  # systemd 定义原样搬过去即可。
  #
  # 这个文件有五个 unit，除了 hindsight 本体都是「这台机器 + 这个包」逼出来的：
  #
  #   hindsight-embeddings  本地转发器：OpenAI /v1/embeddings → ark
  #                         /embeddings/multimodal（见下面的长注释）
  #   hindsight-db-init     以 postgres 身份建 pgvector 等扩展
  #   hindsight             服务本体（API + MCP）
  #   hindsight-control-plane  Web UI（Next.js），只读页面 + 调 API，不存数据
  #
  # UI 和 API 都只监听回环（devbox 没有反代/证书）：本地用就直接开，从别的
  # 机器用就开两条隧道：
  #   ssh -L 8888:127.0.0.1:8888 -L 9999:127.0.0.1:9999 devbox
  # 然后浏览器开 http://127.0.0.1:9999（UI 会去调 8888）。
  # UI 默认不设访问口令（日志里会打 "No API key configured (public access)"）：
  # API 本身也没有认证，给 UI 单方面加锁意义不大，两个都在回环上就行。
  # 真要加就设 HINDSIGHT_CP_ACCESS_KEY（值要自己发），那时建议顺手把 API 也从
  # 回环挪到反代后面。
  #
  # 几个关键决定：
  #
  #  1. LLM 走内网 ark 网关（https://ark-cn-beijing.bytedance.net/api/v3，
  #     就是 modules/scene/work.nix 给 pi 用的那个）的 OpenAI 兼容
  #     /chat/completions。实测 retain / recall 都用它跑通。
  #  2. Embeddings 用 ark 上的 doubao-embedding-vision 接入点
  #     （ep-20261109153520-pp9z2，2048 维），但**不能直接配**：
  #       · hindsight 1.3.2 的 embeddings provider 只有 tei / local / onnx /
  #         openai / openai-codex / openrouter / requesty / hindsight /
  #         zeroentropy / nvidia / cohere / litellm / litellm-sdk / google，
  #         没有 multimodal 这一路，也没有自定义类注入；
  #       · 这个接入点只在 /api/v3/embeddings/multimodal 上可用，响应体是
  #         {"data": {"embedding": [...]}}（data 是对象、不是 OpenAI 的数组）；
  #       · 一次请求里放多条 input 会被**融合成一条向量**，不是每条一个。
  #     所以加了一个 ~130 行的本地转发器（hindsight-embeddings，只用 python
  #     标准库）：按「每条文本一次 ark 请求」转发，再拼回 OpenAI 的 data[] 形状。
  #     它只监听 127.0.0.1，带有限并发。
  #
  #     维度必须从 2048 降到 1024：pgvector 的 HNSW 索引上限是 2000 维，2048
  #     会让 alembic 迁移直接失败（"Embedding dimension 2048 exceeds pgvector
  #     HNSW index limit of 2000"）。ark 这个接入点的 dimensions 只接受 1024 和
  #     2048（512/768/1536 都是 400 InvalidParameter），所以用 1024。
  #
  #     如果以后愿意在控制台建一个**文本** embedding 接入点，且它在标准的
  #     /api/v3/embeddings 上可用，那么可以直接把 EMBEDDINGS_* 指向 ark、
  #     删掉 hindsight-embeddings 这个 unit（文件里标了 TODO 的位置）。
  #  3. Reranker 用 `rrf`（只把 vector / BM25 / graph 各路召回的名次融合，不调
  #     模型）：slim 包没有 torch / sentence-transformers，`local` 会 ImportError，
  #     而 ark 没有 OpenAI 兼容的 rerank 端点。
  #  4. 数据库复用 devbox 已经跑着的 postgres（gitea / niks3 / nixbot 都在用）：
  #     unix socket + peer 认证（服务用户 hindsight ↔ 同名 role），配置里不出现
  #     数据库密码。扩展要超级用户才能建（pgvector 的 vector.control 没声明
  #     trusted，库 owner 建不了），所以另起一个 oneshot 用 postgres 身份建。
  #  5. API key 复用 modules/features/api-keys.nix 的共享 clan var
  #     （vars/shared/ark-api-key/key，fish 里的 $ARK_API_KEY）。服务进程不经过
  #     fish，所以用 sops 模板渲染成 EnvironmentFile 交给 systemd；读它的是
  #     systemd（root），文件权限保持默认的 root:root 0400 就够，不需要给服务
  #     用户加组。
  flake.sysModules.hindsight =
    {
      config,
      lib,
      pkgs,
      inputs',
      ...
    }:
    let
      # llm-agents 的包名就是 `hindsight`，meta.mainProgram = hindsight-api。
      # `inputs'` 在 perSystem 里已经是「当前 system 的投影」，不要再写 .${system}。
      package = inputs'.llm-agents.packages.hindsight;
      # Web UI（Next.js standalone）。它只读页面 + 把操作转发给 API，自己无状态。
      controlPlanePackage = inputs'.llm-agents.packages.hindsight-control-plane;

      database = "hindsight";

      arkBaseUrl = "https://ark-cn-beijing.bytedance.net/api/v3";

      # 两个都是 ark 的「推理接入点 id」，模型名本身不允许直接用
      # （会报 InvalidEndpointOrModel.ModelIDAccessDisabled）。
      # 换之前先确认它在网关里、且这把 key 有权限：
      #   curl -fsS "$ARK/models" -H "Authorization: Bearer $ARK_API_KEY"
      # （$ARK_API_KEY 在 fish 里现成有：api-keys 已经把共享 var set -gx 进去了。）
      llmModel = "ep-20261120164206-s7lsp"; # deepseek（chat/completions）
      embeddingsModel = "ep-20261109153520-pp9z2"; # doubao-embedding-vision-251215

      embeddingsPort = 3120;
      apiPort = 8888;
      controlPlanePort = 9999;

      # ── OpenAI /v1/embeddings → ark /embeddings/multimodal 的转发器 ──
      # 只做一件事：hindsight 按 OpenAI 协议发一批文本，这里按「一条文本一次
      # ark 请求」拆开发（ark 的多条 input 会被融合成一条向量，不能用），再把
      # 结果拼回 OpenAI 的 data[]。并发上限由 ARK_EMBEDDINGS_CONCURRENCY 控制，
      # 避免把 ark 的 TPM 打满。
      embeddingsShim =
        pkgs.writers.writePython3Bin "hindsight-ark-embeddings"
          {
            doCheck = false; # 单文件脚本，不值得为 flake8 的行宽等风格规则绕
          }
          ''
            """OpenAI 兼容的 /v1/embeddings → ark /embeddings/multimodal 转发器。"""

            import json
            import os
            from concurrent.futures import ThreadPoolExecutor
            from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
            from urllib import error, request

            ARK_URL = os.environ["ARK_EMBEDDINGS_URL"]
            ARK_MODEL = os.environ["ARK_EMBEDDINGS_MODEL"]
            ARK_KEY = os.environ["ARK_EMBEDDINGS_API_KEY"]
            # 默认 1024 维：pgvector HNSW 上限 2000，而 ark 只接受 1024/2048。
            ARK_DIMENSIONS = int(os.environ.get("ARK_EMBEDDINGS_DIMENSIONS", "1024"))
            PORT = int(os.environ.get("EMBEDDINGS_SHIM_PORT", "3120"))
            CONCURRENCY = max(1, int(os.environ.get("ARK_EMBEDDINGS_CONCURRENCY", "4")))
            TIMEOUT = float(os.environ.get("ARK_EMBEDDINGS_TIMEOUT_SECONDS", "60"))


            def embed_one(text, dimensions):
                """一条文本一次 ark 请求（多条 input 会被融合成一条向量）。"""
                payload = json.dumps(
                    {
                        "model": ARK_MODEL,
                        "input": [{"type": "text", "text": text}],
                        "dimensions": dimensions,
                    }
                ).encode("utf-8")
                req = request.Request(
                    ARK_URL,
                    data=payload,
                    method="POST",
                    headers={
                        "Content-Type": "application/json",
                        "Authorization": "Bearer " + ARK_KEY,
                    },
                )
                try:
                    with request.urlopen(req, timeout=TIMEOUT) as resp:
                        body = json.load(resp)
                except error.HTTPError as exc:
                    detail = exc.read().decode("utf-8", "replace")[:400]
                    raise RuntimeError("ark HTTP %s: %s" % (exc.code, detail))
                vector = (body.get("data") or {}).get("embedding")
                if not isinstance(vector, list):
                    raise RuntimeError("unexpected ark response: " + json.dumps(body)[:400])
                return vector


            class Handler(BaseHTTPRequestHandler):
                protocol_version = "HTTP/1.1"

                def _send(self, code, payload):
                    body = json.dumps(payload).encode("utf-8")
                    self.send_response(code)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)

                def do_GET(self):
                    if self.path.rstrip("/") in ("", "/health", "/v1/health"):
                        self._send(200, {"status": "ok", "model": ARK_MODEL})
                    else:
                        self._send(404, {"error": {"message": "not found"}})

                def do_POST(self):
                    if not self.path.rstrip("/").endswith("/embeddings"):
                        self._send(404, {"error": {"message": "not found"}})
                        return
                    try:
                        length = int(self.headers.get("Content-Length") or 0)
                        payload = json.loads(self.rfile.read(length) or b"{}")
                        inputs = payload.get("input")
                        if isinstance(inputs, str):
                            inputs = [inputs]
                        if not isinstance(inputs, list) or not inputs:
                            raise ValueError("input must be a string or a non-empty list")
                        texts = []
                        for item in inputs:
                            if not isinstance(item, str):
                                raise ValueError("only text input is supported")
                            texts.append(item)
                        # hindsight 配了 EMBEDDINGS_OPENAI_DIMENSIONS 就会带上这个字段，
                        # 转发给 ark；没带就用默认值。
                        dimensions = payload.get("dimensions") or ARK_DIMENSIONS
                        with ThreadPoolExecutor(max_workers=CONCURRENCY) as pool:
                            vectors = list(
                                pool.map(lambda text: embed_one(text, dimensions), texts)
                            )
                    except Exception as exc:
                        # 原样回给 hindsight：它的 openai provider 会按 5xx 重试。
                        self._send(
                            500, {"error": {"message": str(exc), "type": "embeddings_shim_error"}}
                        )
                        return
                    self._send(
                        200,
                        {
                            "object": "list",
                            "model": payload.get("model") or ARK_MODEL,
                            "data": [
                                {"object": "embedding", "index": i, "embedding": v}
                                for i, v in enumerate(vectors)
                            ],
                            "usage": {"prompt_tokens": 0, "total_tokens": 0},
                        },
                    )


            if __name__ == "__main__":
                ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
          '';
    in
    {
      # 数据库（幂等）：库 + role 都交给 postgresql-setup 的 ensure* 建，
      # 这里只声明。ensureDBOwnership 让 role 成为库的 owner，hindsight 的
      # alembic 迁移才有权限建表。
      services.postgresql = {
        ensureDatabases = [ database ];
        ensureUsers = [
          {
            name = database;
            ensureDBOwnership = true;
          }
        ];

        # pgvector 不在 postgres 自带的 contrib 里，要装进 postgres 的闭包才能被
        # CREATE EXTENSION 找到。用 package.pkgs 那份（而不是顶层的
        # pkgs.postgresqlPackages）保证和 services.postgresql.package 的大版本
        # 一致——扩展和 postgres 的大版本不匹配时加载直接失败。devbox 现在是
        # postgresql_18。代价：postgres 的闭包变了，activate 时
        # postgresql.service 会重启一次（数据目录不受影响）。
        extensions = [ config.services.postgresql.package.pkgs.pgvector ];
      };

      # 建扩展必须超级用户。hindsight 自己的迁移也会尝试建 vector（见
      # hindsight_api/migrations.py 的 _ensure_pgvector_extension_in_public），
      # 但它连的是库 owner，权限不够时会直接 raise「pgvector extension is
      # required」，服务起不来，所以这里先建好。
      #
      # btree_gin 是可选的（迁移代码里明确写了拿不到就退回全库扫描的索引），
      # 顺手一起建掉，省一条 warning。
      systemd.services.hindsight-db-init = {
        description = "hindsight 数据库初始化（pgvector / pg_trgm / btree_gin）";
        wantedBy = [ "multi-user.target" ];
        requires = [ "postgresql.service" ];
        after = [
          "postgresql.service"
          # 库和 role 是它建的（ensureDatabases / ensureUsers）
          "postgresql-setup.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "postgres";
          Group = "postgres";
        };
        path = [ config.services.postgresql.finalPackage ];
        script = ''
          psql -v ON_ERROR_STOP=1 -d ${database} \
            -c 'CREATE EXTENSION IF NOT EXISTS vector' \
            -c 'CREATE EXTENSION IF NOT EXISTS pg_trgm' \
            -c 'CREATE EXTENSION IF NOT EXISTS btree_gin'
        '';
      };

      # LLM 的 key → systemd 的 EnvironmentFile（sops 模板里是占位符，真正的
      # 替换由 sops-install-secrets 完成，所以两个服务都排在它后面启动）。
      # 转发器用的是同一把 ark key，但单独给一个变量名，免得混淆。
      sops.templates."hindsight.env".content = ''
        HINDSIGHT_API_LLM_API_KEY=${config.sops.placeholder."vars/shared/ark-api-key/key"}
        ARK_EMBEDDINGS_API_KEY=${config.sops.placeholder."vars/shared/ark-api-key/key"}
      '';

      systemd.services.hindsight-embeddings = {
        description = "hindsight 的 embeddings 转发器（OpenAI /v1/embeddings → ark multimodal）";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network.target"
          "sops-install-secrets.service"
        ];
        environment = {
          ARK_EMBEDDINGS_URL = "${arkBaseUrl}/embeddings/multimodal";
          ARK_EMBEDDINGS_MODEL = embeddingsModel;
          # pgvector HNSW 上限 2000 维，而 ark 只给 1024/2048，所以固定 1024。
          ARK_EMBEDDINGS_DIMENSIONS = "1024";
          EMBEDDINGS_SHIM_PORT = toString embeddingsPort;
          # ark 的 TPM 有限，一条文本一次请求，所以并发别开太大；hindsight 侧
          # 还有 MAX_CONCURRENT_REQUESTS / BATCH_SIZE 两层，见下面。
          ARK_EMBEDDINGS_CONCURRENCY = "4";
          PYTHONUNBUFFERED = "1";
          # 内网直连，别走宿主/代理；请求头里的 key 已经够鉴权。
          no_proxy = "ark-cn-beijing.bytedance.net,127.0.0.1,localhost";
        };
        serviceConfig = {
          ExecStart = lib.getExe embeddingsShim;
          EnvironmentFile = config.sops.templates."hindsight.env".path;
          DynamicUser = true;
          Restart = "always";
          RestartSec = 5;
        };
      };

      systemd.services.hindsight = {
        description = "Hindsight 记忆服务（hindsight-api）";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network.target"
          "postgresql.service"
          "hindsight-db-init.service"
          "hindsight-embeddings.service"
          "sops-install-secrets.service"
        ];
        # 扩展没建好就不要起：迁移会失败，然后 Restart=always 把它拖成重启风暴。
        requires = [ "hindsight-db-init.service" ];
        # embeddings 转发器不是硬依赖：启动时的维度探测会重试，失败也只是
        # exit + Restart 再来一次。
        wants = [ "hindsight-embeddings.service" ];

        environment = {
          # 只监听回环：devbox 没有反代/证书，也没开防火墙。要从别的机器用就
          #   ssh -L 8888:127.0.0.1:8888 devbox
          # 或者让 pi / 其他 agent 直接连 http://127.0.0.1:8888/mcp。
          HINDSIGHT_API_HOST = "127.0.0.1";
          HINDSIGHT_API_PORT = toString apiPort;

          # 后台 worker 的身份。默认取主机名，显式钉住的意义是：进程被杀时它
          # claim 的 operation 靠这个名字被下一次启动认领回来（官方文档：容器里
          # 一定要设，否则每次重启换名字，旧任务永远挂着）。
          HINDSIGHT_API_WORKER_ID = "hindsight";

          # unix socket + peer 认证：服务用户（DynamicUser → hindsight）与同名
          # role 对上，配置里不需要数据库密码，也不用改 pg_hba。
          #
          # 必须写成 `hindsight@/hindsight` 这种「空 host + user@」的形式，不能
          # 写成 `postgresql:///hindsight?...`：hindsight 1.3.2 的 to_libpq_url()
          # 用 urlunsplit() 重拼 URL，netloc 为空时会拼成
          # `postgresql:/hindsight?...`（只剩一个斜杠），SQLAlchemy 直接
          # "Could not parse SQLAlchemy URL"，alembic 迁移全挂。给个 user@ 占住
          # netloc 就绕开了（asyncpg 和 libpq 都仍然走 ?host= 那个 socket 目录）。
          HINDSIGHT_API_DATABASE_URL = "postgresql://${database}@/${database}?host=/run/postgresql";

          # ── LLM：抽取事实 / 去重 / reflect 都调它 ──
          HINDSIGHT_API_LLM_PROVIDER = "openai"; # 走 ark 的 OpenAI 兼容端点
          HINDSIGHT_API_LLM_BASE_URL = arkBaseUrl;
          HINDSIGHT_API_LLM_MODEL = llmModel;

          # ── Embeddings：本地转发器 → ark multimodal ──
          # 变量名里带 provider 段（EMBEDDINGS_OPENAI_*）：写成
          # HINDSIGHT_API_EMBEDDINGS_BASE_URL 会被忽略，然后悄悄退回
          # api.openai.com（外网不通 → 401），这是官方文档专门列出来的坑。
          # TODO(去掉转发器)：如果 ark 上有了可在标准 /api/v3/embeddings 调用的
          # 文本接入点，把 BASE_URL 改回 ${arkBaseUrl}、MODEL 改成那个 ep、
          # 删掉下面两行并发参数和 hindsight-embeddings 这个 unit。
          HINDSIGHT_API_EMBEDDINGS_PROVIDER = "openai";
          HINDSIGHT_API_EMBEDDINGS_OPENAI_BASE_URL = "http://127.0.0.1:${toString embeddingsPort}/v1";
          HINDSIGHT_API_EMBEDDINGS_OPENAI_MODEL = embeddingsModel; # 转发器只回显，不校验
          # provider=openai 硬性要求有 key（否则启动就 ValueError）；转发器不看它。
          HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY = "local";
          # 告诉 hindsight 维度：既跳过启动时的探测请求，也会作为 dimensions
          # 字段发过来（转发器原样转给 ark）。必须和 ARK_EMBEDDINGS_DIMENSIONS 一致。
          HINDSIGHT_API_EMBEDDINGS_OPENAI_DIMENSIONS = "1024";
          # 转发器把每条文本拆成一次 ark 请求，所以 batch 别开大（默认 100），
          # 否则一次 retain 会瞬间打出一堆请求；两层相乘就是同时在飞的 ark 请求数。
          HINDSIGHT_API_EMBEDDINGS_OPENAI_BATCH_SIZE = "8";
          HINDSIGHT_API_EMBEDDINGS_MAX_CONCURRENT_REQUESTS = "4";
          # doubao-embedding-vision 的纯文本上限没写在文档里，按 4096 保守截断
          # （hindsight 用自己的分词器算，中文/代码会偏多）。
          HINDSIGHT_API_EMBEDDINGS_MAX_INPUT_TOKENS = "4096";

          # ── Reranker ──
          # rrf = reciprocal rank fusion，不调模型（见文件头的说明）。
          HINDSIGHT_API_RERANKER_PROVIDER = "rrf";

          # retain 时调结构化输出。ark 的网关如果以后对 response_format 挑食，
          # 表现是 retain 报 400 或者 JSONDecodeError，那时可以先试
          # HINDSIGHT_API_LLM_OPENAI_COMPATIBLE_JSON_MODE = "false"
          # （schema 只留在 prompt 里），再考虑 STRICT_SCHEMA。

          # DynamicUser 的 home 就是 StateDirectory（下面 serviceConfig 里），
          # 所以 hindsight 往 ~/.hindsight 写的东西会落在 /var/lib/hindsight 下。
          HOME = "/var/lib/hindsight";
        };

        serviceConfig = {
          ExecStart = lib.getExe package;

          DynamicUser = true;
          StateDirectory = "hindsight";

          EnvironmentFile = config.sops.templates."hindsight.env".path;

          Restart = "always";
          RestartSec = 5;
          # 关停时最多要 60s 把手上的 operation 交回队列（官方 docker 的
          # --stop-timeout 75 就是为这个）。systemd 默认 90s，但显式写出来，
          # 免得以后有人调 TimeoutSec 时把交接时间砍掉。
          TimeoutStopSec = 75;
        };
      };

      # Web UI（Control Plane）：Next.js standalone 里的 node 服务，自己无状态，
      # 只把页面上的操作转发给 API。
      #
      # 几个参数都是命令行显式传的：HOSTNAME / PORT 这两个环境变量名太通用，
      # 万一被宿主环境或别的 unit 设过，服务会莫名其妙监听 0.0.0.0 或换端口。
      # 绑定分明为 127.0.0.1，上游默认是 0.0.0.0（那会直接把这个内部存储界面
      # 暴露到公司内网）。
      systemd.services.hindsight-control-plane = {
        description = "Hindsight Control Plane（Web UI）";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network.target"
          "hindsight.service"
        ];
        wants = [ "hindsight.service" ];
        environment = {
          HINDSIGHT_CP_DATAPLANE_API_URL = "http://127.0.0.1:${toString apiPort}";
          # Next.js 不去连 telemetry，也避免它往只读的 store 路径里写缓存。
          NEXT_TELEMETRY_DISABLED = "1";
          HOME = "/var/lib/hindsight-control-plane";
        };
        serviceConfig = {
          ExecStart = "${controlPlanePackage}/bin/hindsight-control-plane --hostname 127.0.0.1 --port ${toString controlPlanePort} --api-url http://127.0.0.1:${toString apiPort}";
          DynamicUser = true;
          StateDirectory = "hindsight-control-plane";
          Restart = "always";
          RestartSec = 5;
        };
      };

      # 自检（部署后手工跑）：
      #   systemctl status hindsight hindsight-embeddings hindsight-control-plane
      #   curl -fsS http://127.0.0.1:8888/health/ready
      #   curl -fsS http://127.0.0.1:3120/health
      #   curl -fsS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9999/dashboard
      #   curl -fsS -X POST http://127.0.0.1:3120/v1/embeddings \
      #     -H 'Content-Type: application/json' -d '{"model":"x","input":["ping"]}'
      #   journalctl -u hindsight -f   # 启动时会打印配置摘要（provider/model/db）
      hm.home.sessionVariables = {
        HINDSIGHT_API_URL = "http://127.0.0.1:${toString apiPort}";
      };
    };
}
