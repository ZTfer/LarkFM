package core

import "fmt"

// ContractError maps to native-v1 feed contract error codes.
type ContractError struct {
	Code    string
	Message string
}

func (e *ContractError) Error() string {
	if e.Message == "" {
		return e.Code
	}
	return fmt.Sprintf("%s: %s", e.Code, e.Message)
}

func ErrEmptyURL() error {
	return &ContractError{Code: "empty-url"}
}

func ErrUnsupportedScheme(scheme string) error {
	return &ContractError{Code: "unsupported-scheme", Message: scheme}
}

func ErrInvalidURL(raw string) error {
	return &ContractError{Code: "invalid-url", Message: raw}
}

func ErrUnsupportedFeed() error {
	return &ContractError{Code: "unsupported-feed"}
}

func ErrMalformedXML() error {
	return &ContractError{Code: "malformed-xml"}
}

// StoreError is a persistence open/read failure shown in the recovery shell.
type StoreError struct {
	Op  string
	Err error
}

func (e *StoreError) Error() string {
	return fmt.Sprintf("store %s: %v", e.Op, e.Err)
}

func (e *StoreError) Unwrap() error { return e.Err }
