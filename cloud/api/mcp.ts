import { guarded, handleMcp } from "../src/http.js";
import { deps } from "../src/runtime.js";

export const maxDuration = 60;
const handle = (request: Request) => { const d = deps(); return guarded(d, () => handleMcp(request, d)); };
export { handle as GET, handle as POST, handle as PUT, handle as DELETE, handle as OPTIONS };
