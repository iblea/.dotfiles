import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// `! ald restart`용 현재 세션 파일 경로 공개 (`!` 셸은 process.env 상속)
export default function restartSessionExtension(pi: ExtensionAPI) {
	pi.on("session_start", (_event, ctx) => {
		if (!ctx.hasUI) return;
		const sessionFile = ctx.sessionManager.getSessionFile();
		if (sessionFile) process.env.ALD_SESSION_FILE = sessionFile;
		else delete process.env.ALD_SESSION_FILE;
	});
}
