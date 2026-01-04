// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Counters.sol";
import "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";

contract AdvancedMintingSystem is Ownable, ERC721 {
    using Counters for Counters.Counter;
    Counters.Counter private _tokennIdCounter;
    mapping(address => bool) _minters;
    bytes32 public merkleRoot;
    mapping(address => uint256) private _mintedCount;
    uint256 public maxMintPerAddress = 1;
    string private _baseTokenURI;
    mapping(uint256 => string) private _tokenAttributes;
    uint256 public mintPrice = 0.05 ether;

    event MintPermissionUpdated(address indexed minter, bool allowed);
    event MerkleRootUpdated(bytes32 newRoot);
    event MetadataUpdated(uint256 tokenId, string attributes);

    constructor(
        string memory name,
        string memory symbol
    ) ERC721(name, symbol) {}

     function tokenURI(
        uint256 tokenId
    ) public view override returns (string memory) {
        require(_exists(tokenId), "Token does not exist");
        string memory baseURI = _baseURI();
        string memory attributes = _tokenAttributes[tokenId];
        if (bytes(attributes).length > 0) {
            return
                string(
                    abi.encodePacked(
                        baseURI,
                        Strings.toString(tokenId),
                        "?attributes=",
                        attributes
                    )
                );
        }
        return string(abi.encodePacked(baseURI, Strings.toString(tokenId)));
    }

    function setMerkleRoot(bytes32 root) external onlyOwner {
        merkleRoot = root;
        emit MerkleRootUpdated(root);
    }

    function setMinter(address minter, bool allowed) external onlyOwner {
        _minters[minter] = allowed;
        emit MintPermissionUpdated(minter, allowed);
    }
    

    function setMaxMintPerAddress(uint256 max) external onlyOwner {
        maxMintPerAddress = max;
    }
   

    function setBaseURI(string calldata baseURI) external onlyOwner {
        _baseTokenURI = baseURI;
    }

    function setTokenAttributes(
        uint256 tokenId,
        string calldata attributes
    ) external {
        require(
            _isApprovedOrOwner(msg.sender, tokenId),
            "Not owner nor approved"
        );
        _tokenAttributes[tokenId] = attributes;
        emit MetadataUpdated(tokenId, attributes);
    }

   

    function mint(
        bytes32[] calldata proof,
        string calldata initialAttributes
    ) external payable onlyMinter(proof) checkMintLimit {
        require(msg.value >= mintPrice, "Insufficient payment");
        uint256 tokenId = _tokennIdCounter.current();
        _tokennIdCounter.increment();
        _safeMint(msg.sender, tokenId);
        if (bytes(initialAttributes).length > 0) {
            _tokenAttributes[tokenId] = initialAttributes;
        }
    }

    function withdraw() external onlyOwner {
        payable(msg.sender).transfer(address(this).balance);
    }

     modifier checkMintLimit() {
        require(
            _mintedCount[msg.sender] < maxMintPerAddress,
            "exceeds maximum mint limit per address"
        );
        _;
        _mintedCount[msg.sender]++;
    }

    modifier onlyMinter(bytes32[] calldata proof) {
        require(
            _minters[msg.sender] ||
                MerkleProof.verify(
                    proof,
                    merkleRoot,
                    keccak256(abi.encodePacked(msg.sender))
                ),
            "caller is not allowed  to mint"
        );
        _;
    }
}
