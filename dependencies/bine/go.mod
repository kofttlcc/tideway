module github.com/cretz/bine

go 1.15

require (
	github.com/stretchr/testify v1.7.0
	golang.org/x/crypto v0.0.0-20210513164829-c07d793c2f9a
	golang.org/x/net v0.0.0-20210525063256-abc453219eb5
)

replace (
	golang.org/x/crypto => ../../Vendor/go-modules/golang.org/x/crypto@v0.54.0
	golang.org/x/net => ../../Vendor/go-modules/golang.org/x/net@v0.57.0
	golang.org/x/sys => ../../Vendor/go-modules/golang.org/x/sys@v0.47.0
	golang.org/x/term => ../../Vendor/go-modules/golang.org/x/term@v0.45.0
	golang.org/x/text => ../../Vendor/go-modules/golang.org/x/text@v0.40.0
)
