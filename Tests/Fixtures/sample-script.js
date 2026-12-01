const input = typeof $request !== "undefined" ? $request.url : "headless";
$done({ status: 200, source: input, ok: true });
