// SPDX-License-Identifier: GPL-3.0-or-later
// 上游机型模板库同步与解析模块（纯改机型组件，独立可复用）
// 上游机型库来源：Seyud/device_faker_config (MIT License, Copyright 2025-2026 Seyud 及社区贡献者)
// 官方仓库：https://github.com/Seyud/device_faker_config
// 官方镜像：https://gitee.com/Seyud/device_faker_config_mirror
// 伪装思路致谢：Seyud/device_faker (GPL-3.0)

(function initUpstreamSpoof(globalObj) {
  'use strict';

  const CACHE_KEY = 'y700_upstream_spoof_cache_v1';

  const ATTRIBUTION = Object.freeze({
    configRepo: 'Seyud/device_faker_config',
    configUrl: 'https://github.com/Seyud/device_faker_config',
    configMirrorUrl: 'https://gitee.com/Seyud/device_faker_config_mirror',
    configLicense: 'MIT',
    fakerRepo: 'Seyud/device_faker',
    fakerUrl: 'https://github.com/Seyud/device_faker',
    fakerLicense: 'GPL-3.0',
    zygiskRepo: 'topjohnwu/zygisk-module-sample',
    zygiskUrl: 'https://github.com/topjohnwu/zygisk-module-sample',
    zygiskLicense: 'MIT',
    ossRepo: 'chenxic462-art/y700-device-spoof',
    ossUrl: 'https://github.com/chenxic462-art/y700-device-spoof',
    ossLicense: 'GPL-3.0',
  });

  const SOURCES = Object.freeze([
    {
      id: 'jsdelivr',
      label: 'jsDelivr CDN',
      url: 'https://cdn.jsdelivr.net/gh/Seyud/device_faker_config@main/dist/templates.toml',
    },
    {
      id: 'github',
      label: 'GitHub Raw',
      url: 'https://raw.githubusercontent.com/Seyud/device_faker_config/main/dist/templates.toml',
    },
  ]);

  const SOURCE_LABELS = Object.freeze({
    jsdelivr: 'jsDelivr CDN',
    github: 'GitHub Raw',
    gitee: 'Gitee 官方镜像',
    cache: '本地缓存',
  });

  const CATEGORY_ORDER = Object.freeze({
    gaming: 0,
    transcend: 1,
    common: 2,
  });

  function unescapeTomlBasic(raw) {
    return raw.replace(/\\(["\\ntr])/g, (_, ch) => {
      if (ch === 'n') return '\n';
      if (ch === 't') return '\t';
      if (ch === 'r') return '\r';
      return ch;
    });
  }

  function parseTomlStringValue(rawVal) {
    const trimmed = rawVal.trim();
    if (!trimmed) return '';
    if (trimmed.startsWith('"')) {
      let out = '';
      let escaped = false;
      for (let i = 1; i < trimmed.length; i += 1) {
        const ch = trimmed[i];
        if (escaped) {
          out += `\\${ch}`;
          escaped = false;
        } else if (ch === '\\') {
          escaped = true;
        } else if (ch === '"') {
          return unescapeTomlBasic(out);
        } else {
          out += ch;
        }
      }
      return unescapeTomlBasic(out);
    }
    if (trimmed.startsWith("'")) {
      const end = trimmed.indexOf("'", 1);
      return end >= 1 ? trimmed.slice(1, end) : trimmed.slice(1);
    }
    return trimmed.replace(/\s+#.*$/, '').trim();
  }

  function sanitizeBuildField(value) {
    return String(value || '')
      .replace(/[\x00-\x1f\x7f]/g, '')
      .trim();
  }

  function isValidBuildField(value) {
    if (!value || value.length > 48 || value.startsWith('-')) return false;
    return /^[A-Za-z0-9._,+() -]+$/.test(value);
  }

  function parseTemplatesToml(tomlText) {
    const lines = String(tomlText || '').split(/\r?\n/);
    let schemaVersion = 1;
    let pendingMeta = null;
    let current = null;
    const templates = [];

    function flushCurrent() {
      if (!current) return;
      const manufacturer = sanitizeBuildField(current.manufacturer);
      const brand = sanitizeBuildField(current.brand);
      const model = sanitizeBuildField(current.model);
      if (isValidBuildField(manufacturer) && isValidBuildField(brand) && isValidBuildField(model)) {
        const rawDevice = sanitizeBuildField(current.device);
        const rawProduct = sanitizeBuildField(current.product || current.name);
        const device = isValidBuildField(rawDevice) ? rawDevice : '';
        const product = isValidBuildField(rawProduct) ? rawProduct : '';
        const marketname = sanitizeBuildField(current.marketname).slice(0, 96);
        const displayName = sanitizeBuildField(current.displayName).slice(0, 96);
        const author = sanitizeBuildField(current.author).slice(0, 96);
        const description = sanitizeBuildField(current.description).slice(0, 140);
        const title = marketname || displayName || `${brand} ${model}`;
        const category = current.category || 'common';
        const brandFolder = current.brandFolder || brand;
        templates.push({
          id: current.id,
          category,
          brandFolder,
          title,
          manufacturer,
          brand,
          model,
          device,
          product,
          marketname,
          author,
          description,
          _search: `${title} ${manufacturer} ${brand} ${model} ${device} ${product} ${brandFolder} ${author} ${description}`.toLowerCase(),
        });
      }
      current = null;
    }

    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i].trim();
      if (!line) continue;

      if (line.startsWith('#')) {
        const metaMatch = line.match(/^#\s*templates\/([^/\s]+)\/([^/\s]+)\/[^\s]+\.toml\s+\S+\s+(.+)$/);
        if (metaMatch) {
          pendingMeta = {
            category: metaMatch[1].toLowerCase(),
            brandFolder: metaMatch[2],
            displayName: metaMatch[3].trim(),
          };
        }
        continue;
      }

      if (line.startsWith('[')) {
        flushCurrent();
        const sectionMatch = line.match(/^\[templates\.(?:"([^"]+)"|'([^']+)'|([^\]]+))\]$/);
        if (sectionMatch) {
          const id = (sectionMatch[1] || sectionMatch[2] || sectionMatch[3] || '').trim();
          current = {
            id,
            category: pendingMeta ? pendingMeta.category : 'common',
            brandFolder: pendingMeta ? pendingMeta.brandFolder : '',
            displayName: pendingMeta ? pendingMeta.displayName : '',
            manufacturer: '',
            brand: '',
            model: '',
            device: '',
            product: '',
            name: '',
            marketname: '',
            author: '',
            description: '',
          };
        }
        pendingMeta = null;
        continue;
      }

      const eqIndex = line.indexOf('=');
      if (eqIndex <= 0) continue;
      const key = line.slice(0, eqIndex).trim();
      const rawValue = line.slice(eqIndex + 1);
      if (!current) {
        if (key === 'schema_version') {
          const parsed = Number(rawValue.trim());
          if (!Number.isNaN(parsed)) schemaVersion = parsed;
        }
        continue;
      }
      if (Object.prototype.hasOwnProperty.call(current, key)) {
        current[key] = parseTomlStringValue(rawValue);
      }
    }

    flushCurrent();

    templates.sort((a, b) => {
      const ca = CATEGORY_ORDER[a.category] ?? 9;
      const cb = CATEGORY_ORDER[b.category] ?? 9;
      if (ca !== cb) return ca - cb;
      return a.title.localeCompare(b.title, 'zh-CN');
    });

    return {
      schemaVersion,
      count: templates.length,
      templates,
    };
  }

  async function fetchTextWithTimeout(url, timeoutMs) {
    const controller = typeof AbortController === 'function' ? new AbortController() : null;
    const timer = controller ? setTimeout(() => controller.abort(), timeoutMs) : null;
    try {
      const res = await fetch(url, {
        method: 'GET',
        cache: 'no-store',
        signal: controller ? controller.signal : undefined,
      });
      if (!res.ok) {
        throw new Error(`HTTP ${res.status}`);
      }
      return await res.text();
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  function saveCache(payload) {
    try {
      globalObj.localStorage.setItem(CACHE_KEY, JSON.stringify(payload));
    } catch (_) {
      // 忽略 WebView 存储配额异常
    }
  }

  function loadCachedTemplates() {
    try {
      const raw = globalObj.localStorage.getItem(CACHE_KEY);
      if (!raw) return null;
      const cached = JSON.parse(raw);
      if (!cached || typeof cached.toml !== 'string' || !cached.toml) return null;
      const parsed = parseTemplatesToml(cached.toml);
      if (!parsed.templates.length) return null;
      return {
        templates: parsed.templates,
        count: parsed.count,
        source: cached.source || 'cache',
        sourceLabel: SOURCE_LABELS[cached.source] || cached.sourceLabel || '本地缓存',
        updatedAt: Number(cached.updatedAt) || 0,
      };
    } catch (_) {
      return null;
    }
  }

  async function fetchTemplates(options = {}) {
    const timeoutMs = Number(options.timeoutMs) || 15000;
    const errors = [];

    if (typeof fetch === 'function') {
      for (let i = 0; i < SOURCES.length; i += 1) {
        const src = SOURCES[i];
        try {
          const toml = await fetchTextWithTimeout(src.url, timeoutMs);
          const parsed = parseTemplatesToml(toml);
          if (parsed.templates.length > 0) {
            const updatedAt = Date.now();
            saveCache({ toml, source: src.id, sourceLabel: src.label, updatedAt });
            return {
              templates: parsed.templates,
              count: parsed.count,
              source: src.id,
              sourceLabel: src.label,
              updatedAt,
            };
          }
          errors.push(`${src.label}: 未解析到有效机型`);
        } catch (err) {
          errors.push(`${src.label}: ${err.message || '请求失败'}`);
        }
      }
    }

    if (typeof options.backendSync === 'function' && typeof options.backendReadCache === 'function') {
      try {
        const meta = await options.backendSync();
        const toml = await options.backendReadCache();
        const parsed = parseTemplatesToml(toml);
        if (parsed.templates.length > 0) {
          const source = (meta && meta.source) || 'gitee';
          const sourceLabel = SOURCE_LABELS[source] || source;
          const updatedAt = Date.now();
          saveCache({ toml, source, sourceLabel, updatedAt });
          return {
            templates: parsed.templates,
            count: parsed.count,
            source,
            sourceLabel,
            updatedAt,
          };
        }
      } catch (err) {
        errors.push(`后端镜像: ${err.message || '同步失败'}`);
      }
    }

    throw new Error(errors.length ? `上游同步失败（${errors[0]}）` : '无法连接上游机型库');
  }

  function filterTemplates(templates, options = {}) {
    const list = Array.isArray(templates) ? templates : [];
    const query = String(options.query || '').trim().toLowerCase();
    const category = options.category || 'gaming';
    const limit = Number(options.limit) || 60;

    let matched;
    if (query) {
      const tokens = query.split(/\s+/).filter(Boolean);
      matched = list.filter((item) => tokens.every((tk) => item._search.includes(tk)));
    } else if (category === 'all') {
      matched = list;
    } else {
      matched = list.filter((item) => item.category === category);
    }

    return {
      items: matched.slice(0, limit),
      total: matched.length,
      hasMore: matched.length > limit,
    };
  }

  const api = Object.freeze({
    ATTRIBUTION,
    SOURCES,
    SOURCE_LABELS,
    parseTemplatesToml,
    fetchTemplates,
    loadCachedTemplates,
    filterTemplates,
  });

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    globalObj.Y700UpstreamSpoof = api;
  }
})(typeof window !== 'undefined' ? window : globalThis);
