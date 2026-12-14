import { execFileSync } from "node:child_process"

export function railsRunner(file, action, id = "") {
  const native = process.env.PWA_TEST_SERVER === "1"
  const command = native ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  let output
  try {
    output = execFileSync(command[0], [...command.slice(1), "runner", file, action, String(id)], {
      encoding: "utf8", env: native ? { ...process.env, RAILS_ENV: "test" } : process.env
    }).trim()
  } catch (error) {
    throw new Error(`${file} ${action} falló: ${error.stdout || ""} ${error.stderr || error.message}`)
  }
  return output ? JSON.parse(output.split("\n").at(-1)) : null
}
