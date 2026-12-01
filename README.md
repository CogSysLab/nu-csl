# Cognitive Systems Lab website

<div align="center">

[![Cognitive Systems Lab](readme_preview/CSLlogo.png)](https://cogsyslab.github.io/nu-csl/)

Website of the Northeastern University **Cognitive Systems Lab (CSL)**, led by Prof. Deniz Erdoğmuş.
Live at **<https://cogsyslab.github.io/nu-csl/>**.

</div>

The site is a Jekyll site that started from [al-folio](https://github.com/alshedivat/al-folio) and was rebuilt for speed on phones:

- **One small stylesheet** (`assets/css/main.scss`) and **one small script** (`assets/js/site.js`). No Bootstrap, MDB, jQuery, Font Awesome or web fonts; icons are inline SVG (`_includes/icon.liquid`).
- **Optimized images**: pages load pre-sized WebP variants (see [Images](#images)).
- **No third-party requests on first load**: the Code page is rendered at build time from the GitHub API, YouTube embeds load only on click, and citation badges are off.

## Where things live

| What                                         | File(s)                                                                                                |
| -------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Home page text, research areas, affiliations | `_pages/about.md` (front matter), layout `_layouts/home.html`                                          |
| Current members (one page each)              | `_members/<last>_<first>.md`                                                                           |
| Alumni (PhD, postdoc, MS)                    | `_data/alumni.yml`                                                                                     |
| Research projects (one page each)            | `_projects/<slug>.md`                                                                                  |
| Publications                                 | `_bibliography/papers.bib` (`status={published}` or `{under review}`, `selected={true}` shows on home) |
| News                                         | `_news/*.md`                                                                                           |
| Code page repositories                       | `_data/repositories.yml` (+ fallback cache `_data/repo_cache.json`)                                    |
| Lab photo strip on the home page             | `_data/gallery.yml`                                                                                    |
| Navigation                                   | front matter `nav: true` and `nav_order` in `_pages/*`                                                 |

### Adding a lab member

Create `_members/lastname_firstname.md`:

```yaml
---
layout: about
group: PhD Students # Faculty | Staff | Postdoctoral Researchers | PhD Students | ...
group_rank: 3 # order of the group on the Team page
lastname: Lastname
title: First Lastname
coadvisor: "Name" # optional
publications: "author^=*Lastname" # optional: lists their papers on their profile
teaser: >
  One or two sentences shown on the Team page card.
profile:
  name: First Lastname
  role: PhD Student
  image: profile_pictures/firstl.jpg # optional; initials are shown if missing
  email: you@northeastern.edu
  website: https://...
  scholar: https://scholar.google.com/citations?user=...
  github: your-github-login
  linkedin: your-linkedin-handle
---
Longer bio for the profile page (Markdown).
```

Then create the optimized photo (see [Images](#images)).

When someone graduates, delete or keep their member file (keeping it keeps their profile page) and add an entry to `_data/alumni.yml` with `year`, `thesis`, and `now` (current position) or `after` (first position after the lab).

### Adding a project

Create `_projects/<slug>.md` with `title`, `summary`, `status` (`active` or `completed`), `importance` (sort order), `sponsor`, `funding`, `years`, `partners`, optional `website`, `code`, `img`, `img_contain: true` (for diagrams) and `img_credit`. The body is Markdown.

## Images

Templates never load original photos. They load WebP variants that you generate once with ImageMagick:

| Image                                           | Variant the site loads                  | Command                                                                                                    |
| ----------------------------------------------- | --------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Profile photo `profile_pictures/x.jpg`          | `profile_pictures/opt/x.webp` (400×400) | `magick x.jpg -auto-orient -resize 400x400^ -gravity center -extent 400x400 -strip -quality 80 opt/x.webp` |
| Project image `projects/.../x.png`              | `x-720.webp` next to it                 | `magick x.png -resize '720x>' -strip -quality 78 x-720.webp`                                               |
| Gallery photo `gallery/x.jpg`                   | `x-720.webp` and `x-1280.webp`          | `magick x.jpg -resize '720x>' -quality 70 x-720.webp` (and `1280x>`)                                       |
| Page banner `header/x.jpg`                      | `x-800.webp` and `x-1600.webp`          | `magick x.jpg -resize '800x>' -quality 66 x-800.webp` (and `1600x>`)                                       |
| Publication preview `publication_preview/x.png` | `publication_preview/thumb/x.webp`      | `magick x.png -resize '480x480>' -strip -quality 78 thumb/x.webp`                                          |

## Code page

`_plugins/github_repos.rb` reads `_data/repositories.yml` during the build, fetches repository and user metadata from the GitHub API (using `GITHUB_TOKEN`, which the deploy workflow passes from `secrets.PAT_TOKEN` or the built-in token), and renders plain HTML cards. If the API is unreachable, it falls back to `_data/repo_cache.json`. Refresh that cache now and then:

```bash
python bin/update_repo_cache.py
```

Set `GITHUB_REPOS_OFFLINE=1` to build from the cache without network access.

## Building locally

With Docker (no local Ruby needed):

```bash
docker run --rm -v "$PWD:/srv/jekyll" -w /srv/jekyll -e JEKYLL_ENV=production \
  --entrypoint bash amirpourmand/al-folio:v0.12.1 \
  -lc "bundle install && bundle exec jekyll build --baseurl /nu-csl"
```

or `docker compose up` to serve with live reload, or `bundle install && bundle exec jekyll serve` with Ruby installed.

## Deployment

Pushing to `main` runs `.github/workflows/jekyll.yml`, which builds the site and deploys it to GitHub Pages. A daily scheduled rebuild (`refresh.yml`) keeps the Code page's star counts current.

## License

Based on [al-folio](https://github.com/alshedivat/al-folio) (MIT). See `LICENSE`.
