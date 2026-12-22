import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const SKILLS = ["ponytail", "i-have-adhd", "caveman", "unslop", "asd-ste100"];
const ROOTS = [
  path.join(os.homedir(), ".agents", "skills"),
  path.join(os.homedir(), ".gemini", "config", "skills"),
];

function stripFrontmatter(text) {
  return text.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, "").trim();
}

function findSkillFile(name) {
  for (const root of ROOTS) {
    const file = path.join(root, name, "SKILL.md");
    if (fs.existsSync(file)) return file;
  }
  return null;
}

const sections = [];
for (const name of SKILLS) {
  const file = findSkillFile(name);
  if (!file) continue;
  const body = stripFrontmatter(fs.readFileSync(file, "utf8"));
  if (!body) continue;
  sections.push(`# ACTIVE SKILL: ${name} (apply every response)\n${body}`);
}

const output = sections.length
  ? {
      injectSteps: [
        {
          systemMessage: {
            systemMessage: sections.join("\n\n"),
          },
        },
      ],
    }
  : {};

process.stdout.write(`${JSON.stringify(output)}\n`);
