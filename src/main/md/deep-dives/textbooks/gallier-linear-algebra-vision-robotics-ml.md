<a id="ch1"></a>
# Linear Algebra for Computer Vision, Robotics, and Machine Learning

> Jean Gallier and Jocelyn Quaintance · University of Pennsylvania, version of 6 December 2024 (free online) · [the PDF in Drive](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

PDF page = printed page. Chapters 1–7 are broken down section by section, each with a summary and search terms. Chapters 8–22 so far have a short chapter summary and terms, with every section listed by its PDF page range. Section ranges stop before each chapter's Summary and Problems pages; those, the Further Readings and the bibliography are not broken out. Sections marked (advanced) are the ones the authors flag as skippable on a first reading. Summaries are in our own words; the text stays in the PDF.

## The book in one paragraph

Volume I of the authors' two-volume course (volume II is optimization theory): a rigorous, computation-aware linear algebra text aimed at vision, robotics and ML. It covers vector spaces, bases and linear maps, matrices, Haar wavelets and Hadamard matrices, direct sums and affine maps, determinants, Gaussian elimination with LU and Cholesky, vector and matrix norms, iterative solvers, duality, Euclidean and Hermitian spaces with QR via Householder, eigenvalues, quaternions and SO(3), spectral theorems, eigenvalue algorithms (QR iteration, Krylov), graph Laplacians and spectral graph drawing, SVD and polar form with pseudo-inverses, PCA and least squares, and finally annihilating polynomials, primary decomposition and the Jordan form.

**Contents**

1. [Introduction](ch1): A tour of what volume I covers and why: the standard theory up to the Jordan form, plus the topics the authors single out for vision, robotics and ML (Haar wavelets and Hadamard matrices, affine maps, norms and the matrix exponential, quaternions and SO(3), graph Laplacians, SVD with PCA, and eigenvalue algorithms).
2. [Vector Spaces, Bases, Linear Maps](ch2): Builds the core vocabulary from scratch: groups, rings and fields, then vector spaces, linear independence, bases and dimension, matrices and their algebra, linear maps with kernel, image and rank, and finally linear forms and dual bases.
3. [Matrices and Linear Maps](ch3): Shows how a choice of bases turns every linear map into a matrix and composition into matrix multiplication, so that Hom(E,F) and matrices are isomorphic algebras.
4. [Haar Bases, Haar Wavelets, Hadamard Matrices](ch4): A worked application chapter: Haar wavelets as a change of basis for compressing signals and images, built up from vectors of length 4 to length 2ⁿ and to matrices, followed by Hadamard matrices.
5. [Direct Sums, Rank-Nullity Theorem, Affine Maps](ch5): Covers ways of combining subspaces and the counting theorems that follow from them: direct products and direct sums, block matrices, the rank–nullity theorem and Grassmann's relation, and the rank of a matrix.
6. [Determinants](ch6): Develops determinants from scratch: permutations and their sign, alternating multilinear maps, existence and uniqueness of the determinant, and its standard properties.
7. [Gaussian Elimination, LU, Cholesky, Echelon Form](ch7): The direct methods for solving linear systems: Gaussian elimination and its matrix form as LU and PA = LU factorizations, pivoting for roundoff, the tridiagonal case, and the Cholesky factorization of symmetric positive definite matrices.
8. [Vector Norms and Matrix Norms](ch8): Norms.
9. [Iterative Methods for Solving Linear Systems](ch9): Iterative solvers.
10. [The Dual Space and Duality](ch10): Dual spaces.
11. [Euclidean Spaces](ch11): Euclidean spaces.
12. [QR-Decomposition for Arbitrary Matrices](ch12): QR decomposition.
13. [Hermitian Spaces](ch13): Hermitian spaces.
14. [Eigenvectors and Eigenvalues](ch14): Eigenvalues and eigenvectors.
15. [Unit Quaternions and Rotations in SO(3)](ch15): Rotations via quaternions.
16. [Spectral Theorems](ch16): Spectral theorems.
17. [Computing Eigenvalues and Eigenvectors](ch17): Numerical eigenvalue methods.
18. [Graphs and Graph Laplacians; Basic Facts](ch18): Graphs and Laplacians.
19. [Spectral Graph Drawing](ch19): Spectral graph drawing.
20. [Singular Value Decomposition and Polar Form](ch20): Singular value decomposition.
21. [Applications of SVD and Pseudo-Inverses](ch21): Applications of SVD.
22. [Annihilating Polynomials; Primary Decomposition](ch22): Polynomials of linear maps.


---

## Introduction

*PDF pp. 13–16*

A tour of what volume I covers and why: the standard theory up to the Jordan form, plus the topics the authors single out for vision, robotics and ML (Haar wavelets and Hadamard matrices, affine maps, norms and the matrix exponential, quaternions and SO(3), graph Laplacians, SVD with PCA, and eigenvalue algorithms). It also flags the themes treated in more depth than usual: duality, dual norms, the orthogonal and unitary groups, and the spectral theorems.

*Terms:* roadmap, applications, duality, dual norms, orthogonal group, unitary group, spectral theorems, slerp, graph Laplacian, PCA, QR algorithm

→ PDF pp. 13–16 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch2"></a>
## Vector Spaces, Bases, Linear Maps

*PDF pp. 17–84*

Builds the core vocabulary from scratch: groups, rings and fields, then vector spaces, linear independence, bases and dimension, matrices and their algebra, linear maps with kernel, image and rank, and finally linear forms and dual bases. It opens with a long motivating section that reads a linear system as a linear combination of columns and previews where the book is heading (SVD, least squares, ridge regression).

**Motivations: Linear Combinations, Linear Independence, Rank**  
Recasts a 3×3 linear system as asking whether a vector is a linear combination of the columns, then uses that view to motivate linear independence, rank, invertibility and the geometric picture of a system as intersecting planes. Ends with a preview of SVD, least squares, ridge and lasso regression, and PCA as later payoffs.  
*Terms:* linear combination, linear system, column space, linear independence, rank, invertible matrix, singular matrix, transpose, orthogonal matrix, SVD, least squares, ridge regression, lasso, PCA  
→ PDF pp. 17–28 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Vector Spaces**  
Reviews the algebra underneath: monoids and groups (with GL(n) and SL(n) as examples), rings, fields and skew fields, then gives the axioms of a real (and general) vector space with standard examples.  
*Terms:* monoid, group, abelian group, GL(n), SL(n), ring, field, skew field, Z/pZ, vector space axioms, scalar multiplication  
→ PDF pp. 29–36 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Indexed Families; the Sum Notation Σ_{i∈I} a_i**  
Explains why the book works with indexed families of vectors rather than sets, and makes sums over a finite index set well defined using associativity and commutativity.  
*Terms:* sequence, indexed family, I-indexed family, sum notation, associativity, commutativity, generalized sums  
→ PDF pp. 37–42 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Linear Independence, Subspaces**  
Defines linear combinations of families, linear independence and dependence, and subspaces, shows that the span of any set is the smallest subspace containing it, and contrasts linear with affine combinations.  
*Terms:* linear combination, linear dependence, linear independence, subspace, span, affine combination, polynomial space R[X]  
→ PDF pp. 42–48 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Bases of a Vector Space**  
Defines spanning families and bases, proves that every finitely generated space has a basis and that all bases have the same size via the replacement lemma, and introduces dimension, lines, planes and hyperplanes, coordinates, and positive and convex combinations along the way.  
*Terms:* finite support, spanning family, generating family, basis, replacement lemma, Steinitz exchange, dimension, infinite dimension, hyperplane, k-plane, coordinates, convex combination, conic combination, Haar basis  
→ PDF pp. 49–56 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Matrices**  
Defines m×n matrices over R or C, matrix sum, scalar multiple and product, the identity and transpose, invertibility (a one-sided inverse is enough for square matrices) and the elementary matrices Eij, with a side remark on modules over rings.  
*Terms:* m×n matrix, matrix product, identity matrix, transpose, inverse matrix, nonsingular, left inverse, elementary matrix Eij, associativity of multiplication, modules, free module  
→ PDF pp. 57–62 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Linear Maps**  
Defines linear maps, their image, kernel and rank, shows a linear map is fixed by its values on a basis, characterizes injective, surjective and bijective maps for finite dimension, and introduces Hom(E,F), endomorphisms, automorphisms and GL(E).  
*Terms:* linear map, linear transformation, homomorphism, image, kernel, rank of a linear map, isomorphism, inverse map, Hom(E, F), endomorphism, automorphism, general linear group GL(E)  
→ PDF pp. 63–72 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Linear Forms and the Dual Space**  
Introduces the dual space of linear forms (covectors) with examples such as the differential, integration and the trace, defines coordinate forms, and proves that a finite-dimensional space has a dual basis. A fuller treatment comes in Chapter 10.  
*Terms:* dual space, linear form, covector, coordinate form, dual basis, trace, bidual, Kronecker delta  
→ PDF pp. 72–74 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch3"></a>
## Matrices and Linear Maps

*PDF pp. 85–112*

Shows how a choice of bases turns every linear map into a matrix and composition into matrix multiplication, so that Hom(E,F) and matrices are isomorphic algebras. It then works out what happens to coordinates and to the matrix of a map when the bases change, ending with similar matrices.

**Representation of Linear Maps by Matrices**  
Given bases of E and F, records the images of the basis vectors of E as the columns of a matrix M(f), and explains the convention for indices and columns.  
*Terms:* matrix of a linear map, bases, columns as images, coordinates, M(f)  
→ PDF pp. 85–90 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Composition of Linear Maps and Matrix Multiplication**  
Proves that the matrix of a composition is the product of the matrices, so the map from Hom(E,F) to matrices is an isomorphism compatible with composition, and restates invertibility in terms of columns.  
*Terms:* composition, matrix multiplication, algebra isomorphism, Hom(E, F) ≅ M(m, n), invertible matrix, linearly independent columns  
→ PDF pp. 90–96 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Change of Basis Matrix**  
Defines the change of basis matrix whose columns express the new basis in the old one, proves it is invertible, and shows how coordinates of a vector transform (with the inverse), with small examples in R² and in polynomials of degree 3.  
*Terms:* change of basis matrix, transition matrix, new coordinates, old coordinates, invertibility, contravariance  
→ PDF pp. 96–100 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Effect of a Change of Bases on Matrices**  
Derives how the matrix of a linear map changes under new bases in the source and target, specializes to an endomorphism with one basis, and defines similar matrices.  
*Terms:* change of bases, M'(f) = Q⁻¹ M(f) P, similar matrices, similarity, endomorphism, conjugation  
→ PDF pp. 101–105 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch4"></a>
## Haar Bases, Haar Wavelets, Hadamard Matrices

*PDF pp. 113–138*

A worked application chapter: Haar wavelets as a change of basis for compressing signals and images, built up from vectors of length 4 to length 2ⁿ and to matrices, followed by Hadamard matrices. It shows how a well-chosen orthogonal basis separates coarse from fine detail.

**Introduction to Signal Compression Using Haar Wavelets**  
Compresses a length-4 signal by averaging and differencing, showing that this is a change to the Haar basis and that dropping small coefficients loses little.  
*Terms:* Haar wavelets, signal compression, averaging, differencing, Haar coefficients, change of basis  
→ PDF pp. 113–114 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Haar Matrices, Scaling Properties of Haar Wavelets**  
Generalizes the construction to signals of length 2ⁿ, defines the Haar matrix Wₙ, and views Haar vectors as piecewise constant functions obtained from a mother wavelet by scaling and shifting.  
*Terms:* Haar basis, Haar matrix Wn, piecewise linear function plf, scaling function, mother wavelet, dilation, translation  
→ PDF pp. 115–120 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Kronecker Product Construction of Haar Matrices**  
Builds Haar matrices recursively with the Kronecker product, which makes the orthogonality of their columns and the correctness of the fast transform evident.  
*Terms:* Kronecker product, tensor product of matrices, recursive construction, orthogonal columns  
→ PDF pp. 120–122 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Multiresolution Signal Analysis with Haar Bases**  
Explains how low-index Haar coefficients carry coarse information and high-index ones carry detail, so a signal can be approximated at several resolutions.  
*Terms:* multiresolution analysis, coarse and fine detail, approximation, wavelet coefficients  
→ PDF pp. 122–124 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Haar Transform for Digital Images**  
Normalizes the Haar transform into an orthogonal matrix and applies it to the rows and columns of an image, then compresses by thresholding small coefficients.  
*Terms:* normalized Haar transform, orthogonal matrix, 2D Haar transform, digital images, image compression, thresholding  
→ PDF pp. 125–130 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Hadamard Matrices**  
Defines Hadamard matrices (±1 entries with orthogonal columns), shows their size must be 1, 2 or a multiple of 4, and gives Sylvester's doubling construction and its link to Walsh functions.  
*Terms:* Hadamard matrix, Sylvester construction, Walsh functions, Walsh–Hadamard matrix, Hadamard conjecture, orthogonal columns  
→ PDF pp. 131–132 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch5"></a>
## Direct Sums, Rank-Nullity Theorem, Affine Maps

*PDF pp. 139–182*

Covers ways of combining subspaces and the counting theorems that follow from them: direct products and direct sums, block matrices, the rank–nullity theorem and Grassmann's relation, and the rank of a matrix. It closes with affine maps, which are linear maps plus a translation and are central in robotics and vision.

**Direct Products**  
Defines the direct product of several vector spaces with its projections and injections.  
*Terms:* direct product, product space, projections, injections  
→ PDF pp. 139–140 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Sums and Direct Sums**  
Defines the sum of subspaces and when it is direct, gives equivalent tests (unique decomposition, trivial intersections, dimensions add), and introduces invariant subspaces.  
*Terms:* sum of subspaces, direct sum, internal direct sum, unique decomposition, complement, invariant subspace, dim(U⊕V)  
→ PDF pp. 140–144 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Matrices of Linear Maps and Multiplication by Blocks**  
Relates direct sums to projections and idempotent maps, represents maps between direct sums by block matrices, and justifies block multiplication carefully, including partitions that are not contiguous, with many examples.  
*Terms:* projection, idempotent map, block matrix, block multiplication, partition of index sets, triangular matrices  
→ PDF pp. 145–158 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Rank-Nullity Theorem; Grassmann’s Relation**  
Proves the rank–nullity theorem and derives Grassmann's relation for dim(U+V), the characterization of hyperplanes as kernels of nonzero linear forms, and the equivalence of injective and surjective for maps between spaces of equal finite dimension; defines the rank of a matrix.  
*Terms:* rank-nullity theorem, nullity, Grassmann's relation, dimension formula, hyperplane, kernel of a linear form, rank of a matrix, injective iff surjective  
→ PDF pp. 158–166 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Affine Maps**  
Introduces translations and affine combinations, defines affine maps as maps preserving them (equivalently linear part plus translation), and shows how to treat them as linear maps one dimension up with an (n+1)×(n+1) matrix, together with affine frames and affine spaces.  
*Terms:* translation, affine combination, barycentric combination, affine map, linear part, affine frame, affine space, (n+1)×(n+1) matrix representation  
→ PDF pp. 166–172 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch6"></a>
## Determinants

*PDF pp. 183–220*

Develops determinants from scratch: permutations and their sign, alternating multilinear maps, existence and uniqueness of the determinant, and its standard properties. Applications include inverses via the adjugate, Cramer's rule, determinants of linear maps, and the Cayley–Hamilton theorem; permanents close the chapter.

**Permutations, Signature of a Permutation**  
Defines permutations, writes them as products of transpositions, and defines the sign of a permutation and shows it equals the parity of the number of inversions.  
*Terms:* permutation, symmetric group, transposition, basic transposition, signature, sign, parity, inversions, two-line notation, one-line notation  
→ PDF pp. 183–187 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Alternating Multilinear Maps**  
Defines multilinear, symmetric and alternating maps and shows that an alternating map changes sign under swapping arguments and vanishes on dependent families.  
*Terms:* multilinear map, n-linear form, bilinear map, symmetric map, alternating map, skew-symmetric  
→ PDF pp. 188–191 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Definition of a Determinant**  
Defines determinants as normalized alternating multilinear maps, constructs them by cofactor (Laplace) expansion, proves uniqueness and the permutation formula, and derives det(Aᵀ) = det(A), det(AB) = det(A)det(B), volume of a parallelotope, Vandermonde and triangular determinants.  
*Terms:* determinant, Laplace expansion, cofactor, permutation formula, det of transpose, multiplicativity, parallelotope, volume, Vandermonde determinant, triangular matrix  
→ PDF pp. 192–200 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Inverse Matrices and Determinants**  
Defines the adjugate matrix and proves A·adj(A) = det(A)·I, so a matrix over a commutative ring is invertible exactly when its determinant is a unit.  
*Terms:* adjugate, classical adjoint, minor, cofactor matrix, inverse formula, commutative ring, unit  
→ PDF pp. 201–202 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Systems of Linear Equations and Determinants**  
Shows that columns are independent iff the determinant is nonzero and gives Cramer's rules for solving a square system, plus the criterion for nontrivial solutions of Ax = 0.  
*Terms:* Cramer's rule, linear system, nonzero determinant, homogeneous system, nontrivial solution  
→ PDF pp. 203–205 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Determinant of a Linear Map**  
Defines the determinant of an endomorphism through any matrix representing it, independent of basis, and the special linear group SL(E).  
*Terms:* determinant of a linear map, basis independence, SL(E), special linear group  
→ PDF p. 206 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Cayley–Hamilton Theorem**  
Defines the characteristic polynomial and proves the Cayley–Hamilton theorem (a matrix satisfies its own characteristic polynomial), for matrices over commutative rings and for linear maps, introducing eigenvalues as its roots.  
*Terms:* characteristic polynomial, Cayley–Hamilton theorem, eigenvalues, adjugate proof  
→ PDF pp. 206–211 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Permanents**  
Introduces the permanent, the sign-free analogue of the determinant, notes that computing it is #P-complete, and mentions the Van der Waerden bound for doubly stochastic matrices.  
*Terms:* permanent, #P-complete, perfect matchings, Van der Waerden conjecture, doubly stochastic matrix  
→ PDF pp. 212–214 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch7"></a>
## Gaussian Elimination, LU, Cholesky, Echelon Form

*PDF pp. 221–300*

The direct methods for solving linear systems: Gaussian elimination and its matrix form as LU and PA = LU factorizations, pivoting for roundoff, the tridiagonal case, and the Cholesky factorization of symmetric positive definite matrices. The second half treats reduced row echelon form, free variables, kernels and particular solutions, and ends with transvections and dilatations generating GL(n) and SL(n).

**Motivating Example: Curve Interpolation**  
Motivates linear systems with C² cubic spline interpolation by Bézier segments, which leads to a tridiagonal system for the control points.  
*Terms:* curve interpolation, cubic spline, Bézier curve, control points, C² continuity, tridiagonal system  
→ PDF pp. 221–224 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Gaussian Elimination**  
Describes Gaussian elimination step by step: choosing a nonzero pivot, swapping rows when needed, eliminating below the pivot, and back substitution on the resulting upper triangular system.  
*Terms:* Gaussian elimination, pivot, pivoting, row swap, upper triangular, back substitution  
→ PDF pp. 225–230 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Elementary Matrices and Row Operations**  
Expresses each elimination step as multiplication by an elementary matrix (row swap, scaling, adding a multiple of a row), which turns elimination into a matrix factorization.  
*Terms:* elementary matrix, row operations, permutation matrix, elimination matrix  
→ PDF pp. 230–232 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**LU-Factorization**  
Shows that an invertible matrix whose leading principal minors are nonzero factors as A = LU with L unit lower triangular, gives the LDU variant, and works examples.  
*Terms:* LU factorization, unit lower triangular, upper triangular, leading principal minors, LDU factorization, Gauss-Jordan factorization  
→ PDF pp. 233–238 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**PA = LU Factorization**  
Proves that every invertible matrix has a factorization PA = LU after a row permutation, and gives a practical algorithm that tracks P, L and U during elimination, with worked examples.  
*Terms:* PA = LU, permutation matrix, row exchanges, LU with pivoting, algorithm  
→ PDF pp. 239–246 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Proof of Theorem 7.5 (advanced)**  
Gives the full proof of the PA = LU theorem (the authors mark it as skippable).  
*Terms:* proof of PA = LU, elimination invariants  
→ PDF pp. 247–252 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Dealing with Roundoff Errors; Pivoting Strategies**  
Shows how tiny pivots amplify roundoff error and introduces partial and complete pivoting, noting that diagonally dominant matrices need no pivoting.  
*Terms:* roundoff error, partial pivoting, complete pivoting, numerical stability, diagonally dominant matrix  
→ PDF pp. 252–253 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Gaussian Elimination of Tridiagonal Matrices**  
Treats tridiagonal systems, relating the pivots to ratios of leading principal minors given by a three-term recurrence, and giving the linear-time LU solve.  
*Terms:* tridiagonal matrix, three-term recurrence, leading principal minors, linear-time solver, Thomas algorithm  
→ PDF pp. 254–255 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**SPD Matrices and the Cholesky Decomposition**  
Defines symmetric (and Hermitian) positive definite matrices, proves the Cholesky factorization A = BBᵀ with B lower triangular, gives the algorithm, and lists equivalent tests for positive definiteness including Sylvester's criterion.  
*Terms:* SPD matrix, HPD matrix, positive definite, Cholesky factorization, Schur complement, Sylvester's criterion, leading principal minors  
→ PDF pp. 256–264 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Reduced Row Echelon Form**  
Defines reduced row echelon form, shows every matrix can be brought to it by row operations, and proves the rank equals the number of pivots.  
*Terms:* reduced row echelon form, rref, pivot, row operations, rank equals pivots, row rank  
→ PDF pp. 265–270 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**RREF, Free Variables, Homogeneous Systems**  
Uses the rref of the augmented matrix to decide solvability, separates pivot and free variables, shows homogeneous systems with more unknowns than equations have nonzero solutions, and computes inverses by row reduction.  
*Terms:* augmented matrix, consistency, free variables, pivot variables, homogeneous system, nontrivial solution, matrix inverse by row reduction  
→ PDF pp. 271–273 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Uniqueness of RREF**  
Proves that the reduced row echelon form of a matrix is unique.  
*Terms:* uniqueness of rref, row equivalence  
→ PDF pp. 274–275 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Solving Linear Systems Using RREF**  
Reads off a particular solution and a basis of the kernel from the rref, so every solution is particular plus kernel, illustrated by computing a basis of 4×4 magic squares.  
*Terms:* particular solution, kernel basis, null space, general solution, magic squares  
→ PDF pp. 276–282 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Elementary Matrices and Columns Operations**  
Applies the same ideas to column operations, giving the rank normal form and showing a matrix and its transpose have the same rank.  
*Terms:* column operations, rank normal form, rank of transpose, row rank equals column rank  
→ PDF p. 282 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Transvections and Dilatations (advanced)**  
Introduces transvections and dilatations as the geometric versions of elementary matrices and proves that they generate GL(n) and that transvections generate SL(n) (marked as advanced).  
*Terms:* transvection, dilatation, hyperplane, generators of GL(n), generators of SL(n)  
→ PDF pp. 283–288 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch8"></a>
## Vector Norms and Matrix Norms

*PDF pp. 301–350*

Norms.

*Terms:* vector norms, matrix norms, condition number, spectral radius

**Normed Vector Spaces**  
→ PDF pp. 301–312 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Matrix Norms**  
→ PDF pp. 313–317 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Subordinate Norms**  
→ PDF pp. 318–324 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Inequalities Involving Subordinate Norms**  
→ PDF pp. 325–326 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Condition Numbers of Matrices**  
→ PDF pp. 327–335 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**An Application of Norms: Inconsistent Linear Systems**  
→ PDF p. 336 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Limits of Sequences and Series**  
→ PDF pp. 337–340 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Matrix Exponential**  
→ PDF pp. 340–342 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch9"></a>
## Iterative Methods for Solving Linear Systems

*PDF pp. 351–374*

Iterative solvers.

*Terms:* Jacobi, Gauss-Seidel, relaxation, convergence

**Convergence of Sequences of Vectors and Matrices**  
→ PDF pp. 351–353 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Convergence of Iterative Methods**  
→ PDF pp. 354–356 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Methods of Jacobi, Gauss–Seidel, and Relaxation**  
→ PDF pp. 356–364 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Convergence of the Methods**  
→ PDF pp. 364–366 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Convergence Methods for Tridiagonal Matrices**  
→ PDF pp. 367–370 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch10"></a>
## The Dual Space and Duality

*PDF pp. 375–408*

Dual spaces.

*Terms:* dual space, annihilators, transpose, hyperplanes

**The Dual Space E* and Linear Forms**  
→ PDF pp. 375–382 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Pairing and Duality Between E and E***  
→ PDF pp. 382–386 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Duality Theorem and Some Consequences**  
→ PDF pp. 387–392 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Bidual and Canonical Pairings**  
→ PDF pp. 392–394 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Hyperplanes and Linear Forms**  
→ PDF p. 394 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Transpose of a Linear Map and of a Matrix**  
→ PDF pp. 395–400 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Properties of the Double Transpose**  
→ PDF pp. 400–402 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Four Fundamental Subspaces**  
→ PDF pp. 402–404 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch11"></a>
## Euclidean Spaces

*PDF pp. 409–462*

Euclidean spaces.

*Terms:* inner product, orthonormal bases, Gram-Schmidt, orthogonal group, isometries

**Inner Products, Euclidean Spaces**  
→ PDF pp. 409–418 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Orthogonality and Duality in Euclidean Spaces**  
→ PDF pp. 418–424 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Adjoint of a Linear Map**  
→ PDF pp. 425–427 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Existence and Construction of Orthonormal Bases**  
→ PDF pp. 428–434 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Linear Isometries (Orthogonal Transformations)**  
→ PDF pp. 435–438 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Orthogonal Group, Orthogonal Matrices**  
→ PDF pp. 438–440 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Rodrigues Formula**  
→ PDF pp. 440–442 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**QR-Decomposition for Invertible Matrices**  
→ PDF pp. 443–448 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Some Applications of Euclidean Geometry**  
→ PDF p. 448 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch12"></a>
## QR-Decomposition for Arbitrary Matrices

*PDF pp. 463–484*

QR decomposition.

*Terms:* QR, Householder reflections

**Orthogonal Reflections**  
→ PDF pp. 463–468 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**QR-Decomposition Using Householder Matrices**  
→ PDF pp. 468–477 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch13"></a>
## Hermitian Spaces

*PDF pp. 485–524*

Hermitian spaces.

*Terms:* Hermitian inner product, unitary group, orthogonal projections

**Hermitian Spaces, Pre-Hilbert Spaces**  
→ PDF pp. 485–494 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Orthogonality, Duality, Adjoint of a Linear Map**  
→ PDF pp. 494–498 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Linear Isometries (Also Called Unitary Transformations)**  
→ PDF pp. 499–500 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Unitary Group, Unitary Matrices**  
→ PDF pp. 501–504 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Hermitian Reflections and QR-Decomposition**  
→ PDF pp. 504–508 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Orthogonal Projections and Involutions**  
→ PDF pp. 509–511 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Dual Norms**  
→ PDF pp. 512–518 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch14"></a>
## Eigenvectors and Eigenvalues

*PDF pp. 525–556*

Eigenvalues and eigenvectors.

*Terms:* eigenvalues, eigenvectors, diagonalization, Schur form, Gershgorin

**Eigenvectors and Eigenvalues of a Linear Map**  
→ PDF pp. 525–532 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Reduction to Upper Triangular Form**  
→ PDF pp. 533–536 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Location of Eigenvalues**  
→ PDF pp. 537–540 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Conditioning of Eigenvalue Problems**  
→ PDF pp. 541–542 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Eigenvalues of the Matrix Exponential**  
→ PDF pp. 543–544 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch15"></a>
## Unit Quaternions and Rotations in SO(3)

*PDF pp. 557–580*

Rotations via quaternions.

*Terms:* unit quaternions, SO(3), SU(2), exponential map

**The Group SU(2) and the Skew Field H of Quaternions**  
→ PDF pp. 557–558 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Representation of Rotation in SO(3) By Quaternions in SU(2)**  
→ PDF pp. 559–564 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Matrix Representation of the Rotation r_q**  
→ PDF pp. 564–566 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**An Algorithm to Find a Quaternion Representing a Rotation**  
→ PDF pp. 566–568 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Exponential Map exp : su(2) → SU(2)**  
→ PDF pp. 569–571 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Quaternion Interpolation (advanced)**  
→ PDF pp. 572–574 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Nonexistence of a “Nice” Section from SO(3) to SU(2)**  
→ PDF pp. 574–576 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch16"></a>
## Spectral Theorems

*PDF pp. 581–616*

Spectral theorems.

*Terms:* normal matrices, symmetric matrices, spectral theorem, Rayleigh quotient, Courant-Fischer

**Introduction**  
→ PDF p. 581 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Normal Linear Maps: Eigenvalues and Eigenvectors**  
→ PDF pp. 581–586 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Spectral Theorem for Normal Linear Maps**  
→ PDF pp. 587–591 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Self-Adjoint and Other Special Linear Maps**  
→ PDF pp. 592–597 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Normal and Other Special Matrices**  
→ PDF pp. 598–600 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Rayleigh–Ritz Theorems and Eigenvalue Interlacing**  
→ PDF pp. 601–605 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Courant–Fischer Theorem; Perturbation Results**  
→ PDF pp. 606–608 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch17"></a>
## Computing Eigenvalues and Eigenvectors

*PDF pp. 617–646*

Numerical eigenvalue methods.

*Terms:* QR algorithm, Hessenberg, shifts, Krylov, Arnoldi, Lanczos, power iteration

**The Basic QR Algorithm**  
→ PDF pp. 619–624 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Hessenberg Matrices**  
→ PDF pp. 625–630 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Making the QR Method More Efficient Using Shifts**  
→ PDF pp. 631–636 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Krylov Subspaces; Arnoldi Iteration**  
→ PDF pp. 636–640 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**GMRES**  
→ PDF p. 640 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Hermitian Case; Lanczos Iteration**  
→ PDF pp. 641–642 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Power Methods**  
→ PDF pp. 642–644 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch18"></a>
## Graphs and Graph Laplacians; Basic Facts

*PDF pp. 647–670*

Graphs and Laplacians.

*Terms:* graph Laplacian, incidence matrix, normalized Laplacian

**Directed Graphs, Undirected Graphs, Weighted Graphs**  
→ PDF pp. 650–656 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Laplacian Matrices of Graphs**  
→ PDF pp. 657–660 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Normalized Laplacian Matrices of Graphs**  
→ PDF pp. 661–664 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Graph Clustering Using Normalized Cuts**  
→ PDF pp. 665–666 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch19"></a>
## Spectral Graph Drawing

*PDF pp. 671–680*

Spectral graph drawing.

*Terms:* spectral drawing, graph embedding

**Graph Drawing and Energy Minimization**  
→ PDF pp. 671–674 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Examples of Graph Drawings**  
→ PDF pp. 674–678 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch20"></a>
## Singular Value Decomposition and Polar Form

*PDF pp. 681–702*

Singular value decomposition.

*Terms:* SVD, polar decomposition

**Properties of f* ∘ f**  
→ PDF pp. 681–686 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Singular Value Decomposition for Square Matrices**  
→ PDF pp. 687–690 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Polar Form for Square Matrices**  
→ PDF pp. 691–692 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Singular Value Decomposition for Rectangular Matrices**  
→ PDF pp. 693–696 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Ky Fan Norms and Schatten Norms**  
→ PDF p. 697 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch21"></a>
## Applications of SVD and Pseudo-Inverses

*PDF pp. 703–736*

Applications of SVD.

*Terms:* pseudo-inverse, least squares, PCA, best low-rank approximation, data compression

**Least Squares Problems and the Pseudo-Inverse**  
→ PDF pp. 703–709 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Properties of the Pseudo-Inverse**  
→ PDF pp. 710–714 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Data Compression and SVD**  
→ PDF pp. 715–716 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Principal Components Analysis (PCA)**  
→ PDF pp. 717–728 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Best Affine Approximation**  
→ PDF pp. 728–732 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)


---

<a id="ch22"></a>
## Annihilating Polynomials; Primary Decomposition

*PDF pp. 737–768*

Polynomials of linear maps.

*Terms:* minimal polynomial, annihilating polynomial, primary decomposition, Jordan form, nilpotent

**Basic Properties of Polynomials; Ideals, GCD’s**  
→ PDF pp. 739–743 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Annihilating Polynomials and the Minimal Polynomial**  
→ PDF p. 744 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Minimal Polynomials of Diagonalizable Linear Maps**  
→ PDF pp. 745–748 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Commuting Families of Linear Maps**  
→ PDF pp. 748–750 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**The Primary Decomposition Theorem**  
→ PDF pp. 751–757 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Jordan Decomposition**  
→ PDF pp. 758–760 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

**Nilpotent Linear Maps and Jordan Form**  
→ PDF pp. 760–766 in [the PDF](https://drive.google.com/file/d/1CBEcgoiWa0IriWJzGwVwt4SDqF_3951m/view)

