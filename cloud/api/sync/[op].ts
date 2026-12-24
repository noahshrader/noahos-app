import { guarded } from "../../src/http.js";
import { handleSync } from "../../src/sync.js";
import { deps } from "../../src/runtime.js";

export const maxDuration = 60;
const handle = (request: Request) => { const d = deps(); return guarded(d, () => handleSync(request, d)); };
export { handle as GET, handle as POST };
