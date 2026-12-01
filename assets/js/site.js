/* CSL site script: tiny, dependency-free (replaces jQuery + Bootstrap JS + MDB + masonry). */
(function () {
  "use strict";
  var doc = document;

  // ---- Mobile navigation
  var header = doc.getElementById("site-header");
  var toggle = header && header.querySelector(".nav-toggle");
  if (toggle) {
    toggle.addEventListener("click", function () {
      var open = header.classList.toggle("nav-open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
      toggle.setAttribute("aria-label", open ? "Close menu" : "Open menu");
    });
    doc.addEventListener("keydown", function (e) {
      if (e.key === "Escape" && header.classList.contains("nav-open")) {
        header.classList.remove("nav-open");
        toggle.setAttribute("aria-expanded", "false");
        toggle.focus();
      }
    });
  }

  // ---- Back to top
  var toTop = doc.querySelector(".to-top");
  if (toTop) {
    var ticking = false;
    window.addEventListener(
      "scroll",
      function () {
        if (ticking) return;
        ticking = true;
        requestAnimationFrame(function () {
          toTop.classList.toggle("show", window.scrollY > 700);
          ticking = false;
        });
      },
      { passive: true }
    );
    toTop.addEventListener("click", function () {
      window.scrollTo({ top: 0 });
    });
  }

  // ---- Publications: abstract / bibtex / award toggles (one panel open per entry)
  doc.addEventListener("click", function (e) {
    var btn = e.target.closest && e.target.closest("[data-pub-toggle]");
    if (!btn) return;
    var entry = btn.closest(".pub");
    if (!entry) return;
    var kind = btn.getAttribute("data-pub-toggle");
    var panel = entry.querySelector(".hidden." + kind);
    if (!panel) return;
    var willOpen = !panel.classList.contains("open");
    entry.querySelectorAll(".hidden.open").forEach(function (p) {
      p.classList.remove("open");
    });
    entry.querySelectorAll("[data-pub-toggle]").forEach(function (b) {
      b.setAttribute("aria-expanded", "false");
    });
    if (willOpen) {
      panel.classList.add("open");
      btn.setAttribute("aria-expanded", "true");
    }
  });

  // ---- Publications: reveal truncated author list (click, Enter or Space)
  function toggleAuthors(el) {
    var full = el.getAttribute("data-full");
    var short = el.getAttribute("data-short");
    el.innerHTML = el.textContent.trim() === short ? full : short;
  }
  doc.addEventListener("click", function (e) {
    var el = e.target.closest && e.target.closest(".more-authors");
    if (el) toggleAuthors(el);
  });
  doc.addEventListener("keydown", function (e) {
    if (e.key !== "Enter" && e.key !== " ") return;
    var el = e.target.closest && e.target.closest(".more-authors");
    if (!el) return;
    e.preventDefault();
    toggleAuthors(el);
  });

  // ---- Gallery prev / next
  doc.querySelectorAll("[data-gallery]").forEach(function (wrap) {
    var track = wrap.querySelector(".gallery");
    if (!track) return;
    wrap.querySelectorAll("[data-dir]").forEach(function (b) {
      b.addEventListener("click", function () {
        var dir = parseInt(b.getAttribute("data-dir"), 10);
        var item = track.querySelector("figure");
        var step = item ? item.getBoundingClientRect().width + 14 : track.clientWidth;
        var max = track.scrollWidth - track.clientWidth - 4;
        var next = track.scrollLeft + dir * step;
        if (next > max + 2) next = 0;
        if (next < -2) next = max;
        track.scrollTo({ left: next, behavior: "smooth" });
      });
    });
  });

  // ---- Generic list filter: <input data-filter="#list" data-filter-items=".repo">
  // data-filter may name several lists ("#a, #b"); matches inside a closed <details> open it.
  function fold(s) {
    s = s.toLowerCase();
    return s.normalize ? s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/ı/g, "i") : s;
  }
  doc.querySelectorAll("input[data-filter]").forEach(function (input) {
    var lists = Array.prototype.slice.call(doc.querySelectorAll(input.getAttribute("data-filter")));
    if (!lists.length) return;
    var sel = input.getAttribute("data-filter-items") || "[data-search]";
    var empty = doc.querySelector(input.getAttribute("data-filter-empty") || "#__none");
    var items = [];
    lists.forEach(function (list) {
      list.querySelectorAll(sel).forEach(function (it) {
        items.push({ el: it, hay: fold(it.getAttribute("data-search") || it.textContent), list: list });
      });
    });
    function run() {
      var q = fold(input.value.trim());
      var shown = 0;
      var perList = new Map();
      items.forEach(function (it) {
        var ok = !q || it.hay.indexOf(q) !== -1;
        it.el.hidden = !ok;
        if (ok) {
          shown++;
          perList.set(it.list, (perList.get(it.list) || 0) + 1);
        }
      });
      lists.forEach(function (list) {
        var section = list.closest("[data-filter-section]");
        if (section) section.hidden = !!q && !perList.get(list);
        var det = list.closest("details");
        if (det && q && perList.get(list)) det.open = true;
      });
      if (empty) empty.hidden = shown !== 0;
    }
    input.addEventListener("input", run);
    if (input.value) run();
  });

  // ---- Chip filters: <div class="filters" data-filter-group="#grid"><button data-value="active">
  doc.querySelectorAll("[data-filter-group]").forEach(function (group) {
    var grid = doc.querySelector(group.getAttribute("data-filter-group"));
    if (!grid) return;
    var buttons = group.querySelectorAll("button[data-value]");
    buttons.forEach(function (b) {
      b.addEventListener("click", function () {
        var v = b.getAttribute("data-value");
        buttons.forEach(function (x) {
          x.setAttribute("aria-pressed", x === b ? "true" : "false");
        });
        grid.querySelectorAll("[data-status]").forEach(function (card) {
          card.hidden = v !== "all" && card.getAttribute("data-status") !== v;
        });
      });
    });
  });

  // ---- Lite YouTube: load the iframe only on click (saves ~1MB on first load)
  doc.addEventListener("click", function (e) {
    var b = e.target.closest && e.target.closest("button[data-youtube]");
    if (!b) return;
    var id = b.getAttribute("data-youtube");
    var iframe = doc.createElement("iframe");
    iframe.src = "https://www.youtube-nocookie.com/embed/" + encodeURIComponent(id) + "?autoplay=1&rel=0";
    iframe.title = b.getAttribute("aria-label") || "YouTube video";
    iframe.allow = "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture";
    iframe.allowFullscreen = true;
    b.replaceWith(iframe);
  });
})();
