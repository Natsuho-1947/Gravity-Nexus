/**
 * 手写转文字的 OCR 算式规范化与安全表达式求值器（零 eval / 零 Function）。
 * 支持 `+ - * / ^`、括号、一元负号、小数，以及常见手写 OCR 符号误识别容错（× ÷ − ＝ x/X）。
 */

export interface EquationEvalResult {
  expression: string;
  normalizedText: string;
  resultText: string;
  fullText: string;
}

export function normalizeMathOcrText(raw: string): string {
  let out: string = '';
  for (let i = 0; i < raw.length; i++) {
    const ch: string = raw.charAt(i);
    if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') {
      continue;
    }
    if (ch === '×' || ch === '✕' || ch === '✖') {
      out += '*';
    } else if (ch === '÷' || ch === '／') {
      out += '/';
    } else if (ch === '−' || ch === '—' || ch === '–' || ch === '－') {
      out += '-';
    } else if (ch === '＋') {
      out += '+';
    } else if (ch === '（') {
      out += '(';
    } else if (ch === '）') {
      out += ')';
    } else if (ch === '＝') {
      out += '=';
    } else if (ch === '。' || ch === '．') {
      out += '.';
    } else if (ch === 'x' || ch === 'X') {
      // 仅在前后是数字或括号时视为乘号，避免误伤普通英文单词
      const prev: string = i > 0 ? raw.charAt(i - 1) : '';
      const next: string = i + 1 < raw.length ? raw.charAt(i + 1) : '';
      const prevNum: boolean = (prev >= '0' && prev <= '9') || prev === ')' || prev === '）' || prev === ' ';
      const nextNum: boolean = (next >= '0' && next <= '9') || next === '(' || next === '（' || next === ' ';
      out += (prevNum && nextNum) ? '*' : ch;
    } else {
      out += ch;
    }
  }
  return out;
}

class SafeExprParser {
  private readonly src: string;
  private pos: number = 0;

  constructor(src: string) {
    this.src = src;
  }

  parse(): number {
    if (this.src.length === 0) {
      return NaN;
    }
    const val: number = this.parseAddSub();
    if (this.pos !== this.src.length || isNaN(val) || !isFinite(val)) {
      return NaN;
    }
    return val;
  }

  private peek(): string {
    return this.pos < this.src.length ? this.src.charAt(this.pos) : '';
  }

  private parseAddSub(): number {
    let left: number = this.parseMulDiv();
    while (!isNaN(left)) {
      const ch: string = this.peek();
      if (ch === '+') {
        this.pos += 1;
        left += this.parseMulDiv();
      } else if (ch === '-') {
        this.pos += 1;
        left -= this.parseMulDiv();
      } else {
        break;
      }
    }
    return left;
  }

  private parseMulDiv(): number {
    let left: number = this.parsePower();
    while (!isNaN(left)) {
      const ch: string = this.peek();
      if (ch === '*') {
        this.pos += 1;
        left *= this.parsePower();
      } else if (ch === '/') {
        this.pos += 1;
        const right: number = this.parsePower();
        if (isNaN(right) || right === 0) {
          return NaN;
        }
        left /= right;
      } else {
        break;
      }
    }
    return left;
  }

  private parsePower(): number {
    let base: number = this.parseUnary();
    if (!isNaN(base) && this.peek() === '^') {
      this.pos += 1;
      const exp: number = this.parsePower();
      if (isNaN(exp) || Math.abs(exp) > 100) {
        return NaN;
      }
      base = Math.pow(base, exp);
    }
    return base;
  }

  private parseUnary(): number {
    const ch: string = this.peek();
    if (ch === '-') {
      this.pos += 1;
      return -this.parseUnary();
    }
    if (ch === '+') {
      this.pos += 1;
      return this.parseUnary();
    }
    return this.parsePrimary();
  }

  private parsePrimary(): number {
    if (this.peek() === '(') {
      this.pos += 1;
      const val: number = this.parseAddSub();
      if (this.peek() !== ')') {
        return NaN;
      }
      this.pos += 1;
      return val;
    }
    const start: number = this.pos;
    let hasDot: boolean = false;
    while (this.pos < this.src.length) {
      const ch: string = this.src.charAt(this.pos);
      if (ch >= '0' && ch <= '9') {
        this.pos += 1;
      } else if (ch === '.' && !hasDot) {
        hasDot = true;
        this.pos += 1;
      } else {
        break;
      }
    }
    if (this.pos === start) {
      return NaN;
    }
    const token: string = this.src.substring(start, this.pos);
    if (token === '.') {
      return NaN;
    }
    return Number(token);
  }
}

export function formatMathResult(value: number): string {
  if (isNaN(value) || !isFinite(value)) {
    return '';
  }
  const rounded: number = Math.round(value * 1000000000) / 1000000000;
  if (Object.is(rounded, -0)) {
    return '0';
  }
  if (Math.abs(rounded - Math.round(rounded)) < 1e-10) {
    return String(Math.round(rounded));
  }
  return String(rounded);
}

/**
 * 若 OCR 文本以 `=`（或 `＝`）结尾且前面是合法算式，返回计算结果；否则返回 null。
 */
export function tryEvaluateEquation(rawText: string): EquationEvalResult | null {
  const cleaned: string = normalizeMathOcrText(rawText);
  if (!cleaned.endsWith('=') || cleaned.length < 2) {
    return null;
  }
  const expr: string = cleaned.substring(0, cleaned.length - 1);
  // 防止出现多等号或空表达式
  if (expr.indexOf('=') >= 0 || expr.length === 0) {
    return null;
  }
  let hasDigit: boolean = false;
  let hasOp: boolean = false;
  for (let i = 0; i < expr.length; i++) {
    const ch: string = expr.charAt(i);
    if (ch >= '0' && ch <= '9') {
      hasDigit = true;
    } else if (ch === '+' || ch === '-' || ch === '*' || ch === '/' || ch === '^') {
      hasOp = true;
    } else if (ch !== '.' && ch !== '(' && ch !== ')') {
      return null;
    }
  }
  if (!hasDigit || !hasOp) {
    return null;
  }
  const parser: SafeExprParser = new SafeExprParser(expr);
  const val: number = parser.parse();
  const resText: string = formatMathResult(val);
  if (resText === '') {
    return null;
  }
  const displayExpr: string = rawText.trim().replace(/[＝=]\s*$/, '');
  return {
    expression: displayExpr,
    normalizedText: expr + '=',
    resultText: resText,
    fullText: displayExpr + '=' + resText
  };
}
