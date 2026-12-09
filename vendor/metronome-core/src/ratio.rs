//! Exact non-negative rational arithmetic on `u128`.
//!
//! All musical positions (beats) and sample positions are kept as exact
//! fractions so that nothing is ever accumulated in floating point. Every
//! operation is checked: overflow yields `None` instead of wrapping, and the
//! caller (program validation) turns that into an error before playback.

use core::cmp::Ordering;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Ratio {
    num: u128,
    den: u128,
}

const fn gcd(mut a: u128, mut b: u128) -> u128 {
    while b != 0 {
        let t = a % b;
        a = b;
        b = t;
    }
    a
}

impl Ratio {
    pub const ZERO: Ratio = Ratio { num: 0, den: 1 };
    pub const ONE: Ratio = Ratio { num: 1, den: 1 };

    /// `num/den`, reduced. `None` if `den == 0`.
    pub const fn new(num: u128, den: u128) -> Option<Ratio> {
        if den == 0 {
            return None;
        }
        let g = gcd(num, den);
        // gcd(0, den) == den, so zero normalises to 0/1.
        Some(Ratio { num: num / g, den: den / g })
    }

    pub const fn int(n: u128) -> Ratio {
        Ratio { num: n, den: 1 }
    }

    pub const fn num(self) -> u128 {
        self.num
    }

    pub const fn den(self) -> u128 {
        self.den
    }

    pub const fn is_zero(self) -> bool {
        self.num == 0
    }

    pub fn checked_add(self, o: Ratio) -> Option<Ratio> {
        // Use the lcm of the denominators to keep numbers small.
        let g = gcd(self.den, o.den);
        let l = (self.den / g).checked_mul(o.den)?;
        let a = self.num.checked_mul(l / self.den)?;
        let b = o.num.checked_mul(l / o.den)?;
        Ratio::new(a.checked_add(b)?, l)
    }

    pub fn checked_mul(self, o: Ratio) -> Option<Ratio> {
        // Cross-reduce first to delay overflow.
        let g1 = gcd(self.num, o.den);
        let g2 = gcd(o.num, self.den);
        let (g1, g2) = (g1.max(1), g2.max(1));
        let num = (self.num / g1).checked_mul(o.num / g2)?;
        let den = (self.den / g2).checked_mul(o.den / g1)?;
        Ratio::new(num, den)
    }

    pub fn checked_mul_int(self, n: u128) -> Option<Ratio> {
        self.checked_mul(Ratio::int(n))
    }

    /// `self / o`; `None` on divide-by-zero or overflow.
    pub fn checked_div(self, o: Ratio) -> Option<Ratio> {
        if o.num == 0 {
            return None;
        }
        self.checked_mul(Ratio { num: o.den, den: o.num })
    }

    pub fn checked_sub(self, o: Ratio) -> Option<Ratio> {
        if self < o {
            return None;
        }
        let g = gcd(self.den, o.den);
        let l = (self.den / g).checked_mul(o.den)?;
        let a = self.num.checked_mul(l / self.den)?;
        let b = o.num.checked_mul(l / o.den)?;
        Ratio::new(a - b, l)
    }

    /// Nearest integer, ties rounded up. `None` on overflow.
    pub fn round(self) -> Option<u128> {
        let twice = self.num.checked_mul(2)?.checked_add(self.den)?;
        Some(twice / self.den.checked_mul(2)?)
    }

    pub fn floor(self) -> u128 {
        self.num / self.den
    }

    pub fn to_f64(self) -> f64 {
        self.num as f64 / self.den as f64
    }
}

impl PartialOrd for Ratio {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for Ratio {
    fn cmp(&self, other: &Self) -> Ordering {
        // a/b ? c/d  <=>  a*d ? c*b. Fall back to division when the product
        // would overflow (compare integer parts, then recurse on remainders).
        match (
            self.num.checked_mul(other.den),
            other.num.checked_mul(self.den),
        ) {
            (Some(l), Some(r)) => l.cmp(&r),
            _ => {
                let (qa, qb) = (self.num / self.den, other.num / other.den);
                if qa != qb {
                    return qa.cmp(&qb);
                }
                let (ra, rb) = (self.num % self.den, other.num % other.den);
                if ra == 0 || rb == 0 {
                    return (ra != 0).cmp(&(rb != 0));
                }
                // ra/da ? rb/db  <=>  db/rb ? da/ra  (reciprocals, reversed)
                let a = Ratio { num: other.den, den: rb };
                let b = Ratio { num: self.den, den: ra };
                a.cmp(&b)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn r(n: u128, d: u128) -> Ratio {
        Ratio::new(n, d).unwrap()
    }

    #[test]
    fn reduces_and_normalises_zero() {
        assert_eq!(r(6, 8), r(3, 4));
        assert_eq!(r(0, 17), Ratio::ZERO);
        assert!(Ratio::new(1, 0).is_none());
    }

    #[test]
    fn arithmetic() {
        assert_eq!(r(1, 3).checked_add(r(1, 6)).unwrap(), r(1, 2));
        assert_eq!(r(2, 3).checked_mul(r(3, 4)).unwrap(), r(1, 2));
        assert_eq!(r(1, 2).checked_div(r(1, 4)).unwrap(), Ratio::int(2));
        assert_eq!(r(3, 4).checked_sub(r(1, 4)).unwrap(), r(1, 2));
        assert!(r(1, 4).checked_sub(r(3, 4)).is_none());
    }

    #[test]
    fn rounding_ties_up() {
        assert_eq!(r(1, 2).round().unwrap(), 1);
        assert_eq!(r(1, 3).round().unwrap(), 0);
        assert_eq!(r(5, 2).round().unwrap(), 3);
        assert_eq!(r(7, 3).round().unwrap(), 2);
    }

    #[test]
    fn ordering_survives_overflowing_cross_products() {
        let big = u128::MAX / 3;
        let a = Ratio::new(big, big - 1).unwrap();
        let b = Ratio::new(big - 1, big - 2).unwrap();
        // (n)/(n-1) is decreasing in n, so a < b.
        assert!(a < b);
        assert_eq!(a.cmp(&a), Ordering::Equal);
        assert!(Ratio::int(2) > Ratio::new(big, big - 1).unwrap());
    }

    #[test]
    fn overflow_is_reported_not_wrapped() {
        assert!(Ratio::int(u128::MAX).checked_mul_int(2).is_none());
        assert!(Ratio::int(u128::MAX).checked_add(Ratio::ONE).is_none());
    }
}
