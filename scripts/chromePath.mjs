// The Chrome binary the browser scripts drive: $CHROME, else this platform's usual install path.
const installed = {
	darwin: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
	win32: 'C:/Program Files/Google/Chrome/Application/chrome.exe',
	linux: '/usr/bin/google-chrome',
};

export function chromePath() {
	if (process.env.CHROME) return process.env.CHROME;
	const path = installed[process.platform];
	if (!path) throw new Error(`no Chrome install path known for ${process.platform}; set CHROME`);
	return path;
}

if (process.argv[1]?.endsWith('chromePath.mjs')) {
	console.log(chromePath());
}
