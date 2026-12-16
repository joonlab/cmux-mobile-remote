// pm2 — 맥마다 하나. 127.0.0.1 에만 바인딩하고 tailnet 노출은 `tailscale serve --https=8797` 가 한다.
// 기계 이름·보내기 모드·상대 맥 주소는 맥마다 다르므로 환경변수로 준다(agent/.env.example 참고):
//   CMR_MACHINE=laptop|home  CMR_SEND=off|allowlist|on  CMR_PEER_URL=https://상대-맥:8797 CMR_PEER_NAME=홈맥
//   pm2 start agent/ecosystem.config.js --update-env
const path = require('path');
const DIR = __dirname;
module.exports = {
  apps: [{
    name: 'cmux-mobile-agent',
    cwd: DIR,
    script: path.join(DIR, '.venv/bin/python'),
    args: `-m uvicorn server:app --app-dir ${DIR} --host 127.0.0.1 --port 7797`,
    interpreter: 'none',
    autorestart: true,
    // 백스톱이지 정상 피크를 조이는 장치가 아니다(관제실 150M 사고 참조) — 넉넉히.
    // 실측: 탭 181개에서 큰 대화 기록을 읽는 순간 350MB 까지 튄다(평소 230MB). 512M 이면 pm2 가 수시로 재시작했다.
    //       새는 게 아니라 순간 피크라 넉넉히 올린다(무응답은 ops/cmux-hang-watch.py 가 잡는다).
    max_memory_restart: '1536M',
    env: {
      PYTHONUNBUFFERED: '1',
      CMR_MACHINE: process.env.CMR_MACHINE || 'laptop',
      CMR_SEND: process.env.CMR_SEND || 'off',
      CMR_SEND_ALLOW: process.env.CMR_SEND_ALLOW || '',
      CMR_PEER_URL: process.env.CMR_PEER_URL || '',
      CMR_PEER_NAME: process.env.CMR_PEER_NAME || '',
      CMR_SCREENLOG: process.env.CMR_SCREENLOG || 'on',
      CMR_SEND_SPAWN: process.env.CMR_SEND_SPAWN || 'off',
      CMR_READ: process.env.CMR_READ || 'on',
      // /api/v1/ports 가 미리보기 프록시와 같은 허용 목록으로 거르도록 같은 값을 넘긴다(없으면 preview.py 기본값)
      ...(process.env.CMR_PREVIEW_PORTS !== undefined ? { CMR_PREVIEW_PORTS: process.env.CMR_PREVIEW_PORTS } : {}),
    },
    out_file: path.join(DIR, 'data/pm2-out.log'),
    error_file: path.join(DIR, 'data/pm2-err.log'),
  }, {
    // P4 dev 서버 미리보기 프록시 — tailnet 노출은 `tailscale serve --bg --https=8795 http://127.0.0.1:7795`
    name: 'cmux-mobile-preview',
    cwd: DIR,
    script: path.join(DIR, '.venv/bin/python'),
    args: `-m uvicorn preview:app --app-dir ${DIR} --host 127.0.0.1 --port 7795 --ws websockets`,
    interpreter: 'none',
    autorestart: true,
    max_memory_restart: '256M',
    // 열 수 있는 포트 허용 목록. 비워 두면(변수 없음) preview.py 의 기본값 "3000-3999,4173,5173-5199,8000-8099"
    env: {
      PYTHONUNBUFFERED: '1',
      ...(process.env.CMR_PREVIEW_PORTS !== undefined ? { CMR_PREVIEW_PORTS: process.env.CMR_PREVIEW_PORTS } : {}),
    },
    out_file: path.join(DIR, 'data/preview-out.log'),
    error_file: path.join(DIR, 'data/preview-err.log'),
  }],
};
