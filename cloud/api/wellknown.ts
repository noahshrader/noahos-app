import { guarded, handleWellKnown } from "../src/http.js";
import { deps } from "../src/runtime.js";

const handle = (request: Request) => { const d = deps(); return guarded(d, () => handleWellKnown(request, d)); };
export { handle as GET, handle as HEAD };
