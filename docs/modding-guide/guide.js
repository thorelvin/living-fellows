// SPDX-License-Identifier: MIT
// Optional help: the guide reads the same without it.
for (const figure of document.querySelectorAll("figure.code")) {
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = "Copy";
  button.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(figure.querySelector("code").textContent + "\n");
      button.textContent = "Copied";
    } catch {
      getSelection().selectAllChildren(figure.querySelector("code"));
      button.textContent = "Press Ctrl+C";
    }
    setTimeout(() => { button.textContent = "Copy"; }, 2000);
  });
  figure.append(button);
}

for (const button of document.querySelectorAll("[data-copy-file]")) {
  const label = button.textContent;
  button.hidden = false;
  button.addEventListener("click", async () => {
    try {
      const answer = await fetch(button.dataset.copyFile);
      if (!answer.ok) throw new Error(answer.status);
      await navigator.clipboard.writeText(await answer.text());
      button.textContent = "Copied. Paste it to your AI";
    } catch {
      button.textContent = "Couldn't copy. Use the download";
    }
    setTimeout(() => { button.textContent = label; }, 4000);
  });
}

const sections = document.querySelectorAll("section.headings");
if (sections.length) {
  const box = document.createElement("input");
  box.type = "search";
  box.id = "find";
  box.placeholder = "spawn, save, door...";
  box.setAttribute("aria-label", "Find a heading");
  sections[0].before(box);
  box.addEventListener("input", () => {
    const words = box.value.toLowerCase().split(/\s+/).filter(Boolean);
    const match = (text) => words.every((word) => text.toLowerCase().includes(word));
    for (const section of sections) {
      const whole = match(section.querySelector("h2").textContent);
      let shown = whole;
      for (const item of section.querySelectorAll("li")) {
        item.hidden = !(whole || match(item.textContent));
        shown = shown || !item.hidden;
      }
      section.hidden = !shown;
    }
  });
}

document.querySelector(".chapter-sidebar [aria-current]")?.scrollIntoView({ block: "nearest" });
